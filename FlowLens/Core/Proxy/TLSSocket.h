#ifndef FL_TLS_SOCKET_H
#define FL_TLS_SOCKET_H

#include <stdint.h>
#include <Security/Security.h>

typedef struct FLTLS FLTLS;

FLTLS *fl_tls_server_new(int fd, SecIdentityRef identity);
FLTLS *fl_tls_client_new(int fd, const char *hostname);
int fl_tls_handshake(FLTLS *t);
long fl_tls_read(FLTLS *t, uint8_t *buf, long maxlen);
long fl_tls_write(FLTLS *t, const uint8_t *buf, long len);
void fl_tls_close(FLTLS *t, int close_fd);

#endif
