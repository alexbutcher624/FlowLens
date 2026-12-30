#include "TLSSocket.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <sys/socket.h>
#include <Security/SecureTransport.h>

struct FLTLS {
    SSLContextRef ctx;
    int fd;
    int isClient;
};

static OSStatus fl_read_cb(SSLConnectionRef conn, void *data, size_t *len) {
    FLTLS *t = (FLTLS *)conn;
    ssize_t n = recv(t->fd, data, *len, 0);
    if (n > 0) {
        *len = (size_t)n;
        return noErr;
    }
    if (n == 0) {
        *len = 0;
        return errSSLClosedGraceful;
    }
    *len = 0;
    if (errno == EAGAIN || errno == EWOULDBLOCK) return errSSLWouldBlock;
    return errSSLInternal;
}

static OSStatus fl_write_cb(SSLConnectionRef conn, const void *data, size_t *len) {
    FLTLS *t = (FLTLS *)conn;
    ssize_t n = send(t->fd, data, *len, 0);
    if (n >= 0) {
        *len = (size_t)n;
        return noErr;
    }
    *len = 0;
    if (errno == EAGAIN || errno == EWOULDBLOCK) return errSSLWouldBlock;
    return errSSLInternal;
}

FLTLS *fl_tls_server_new(int fd, SecIdentityRef identity) {
    if (!identity) return NULL;
    FLTLS *t = calloc(1, sizeof(FLTLS));
    if (!t) return NULL;
    t->fd = fd;
    t->ctx = SSLCreateContext(kCFAllocatorDefault, kSSLServerSide, kSSLStreamType);
    if (!t->ctx) { free(t); return NULL; }
    SSLSetIOFuncs(t->ctx, fl_read_cb, fl_write_cb);
    SSLSetConnection(t->ctx, (SSLConnectionRef)t);
    const void *keys[] = { kSecClass };
    const void *values[] = { kSecClassIdentity };
    (void)keys; (void)values;
    CFArrayRef certs = CFArrayCreate(kCFAllocatorDefault, (const void **)&identity, 1, &kCFTypeArrayCallBacks);
    SSLSetCertificate(t->ctx, certs);
    CFRelease(certs);
    SSLSetProtocolVersionMin(t->ctx, kTLSProtocol12);
    return t;
}

FLTLS *fl_tls_client_new(int fd, const char *hostname) {
    FLTLS *t = calloc(1, sizeof(FLTLS));
    if (!t) return NULL;
    t->fd = fd;
    t->isClient = 1;
    t->ctx = SSLCreateContext(kCFAllocatorDefault, kSSLClientSide, kSSLStreamType);
    if (!t->ctx) { free(t); return NULL; }
    SSLSetIOFuncs(t->ctx, fl_read_cb, fl_write_cb);
    SSLSetConnection(t->ctx, (SSLConnectionRef)t);
    SSLSetProtocolVersionMin(t->ctx, kTLSProtocol12);
    if (hostname && hostname[0]) {
        SSLSetPeerDomainName(t->ctx, hostname, strlen(hostname));
    }
    SSLSetSessionOption(t->ctx, kSSLSessionOptionBreakOnServerAuth, true);
    return t;
}

int fl_tls_handshake(FLTLS *t) {
    if (!t || !t->ctx) return 0;
    time_t deadline = time(NULL) + 20;
    int loops = 0;
    while (1) {
        if (time(NULL) > deadline || loops++ > 400) return 0;
        OSStatus st = SSLHandshake(t->ctx);
        if (st == noErr) return 1;
        if (t->isClient && st == errSSLServerAuthCompleted) continue;
        if (st == errSSLWouldBlock) continue;
        return 0;
    }
}

long fl_tls_read(FLTLS *t, uint8_t *buf, long maxlen) {
    if (!t || !t->ctx || maxlen <= 0) return -1;
    for (int i = 0; i < 120; i++) {
        size_t processed = 0;
        OSStatus st = SSLRead(t->ctx, buf, (size_t)maxlen, &processed);
        if (processed > 0) return (long)processed;
        if (st == noErr) continue;
        if (st == errSSLWouldBlock) continue;
        if (st == errSSLClosedGraceful || st == errSSLClosedNoNotify) return 0;
        return -1;
    }
    return -1;
}

long fl_tls_write(FLTLS *t, const uint8_t *buf, long len) {
    if (!t || !t->ctx) return -1;
    long total = 0;
    int spins = 0;
    while (total < len) {
        size_t written = 0;
        OSStatus st = SSLWrite(t->ctx, buf + total, (size_t)(len - total), &written);
        total += (long)written;
        if (st == noErr) continue;
        if (st == errSSLWouldBlock) {
            if (spins++ > 200) return -1;
            continue;
        }
        return total > 0 ? total : -1;
    }
    return total;
}

void fl_tls_close(FLTLS *t, int closeFd) {
    if (!t) return;
    if (t->ctx) {
        SSLClose(t->ctx);
        CFRelease(t->ctx);
        t->ctx = NULL;
    }
    if (closeFd && t->fd >= 0) {
        shutdown(t->fd, SHUT_RDWR);
        close(t->fd);
    }
    free(t);
}
