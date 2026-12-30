import Foundation
import JavaScriptCore

enum JSError: Error, LocalizedError {
    case syntax(String)
    case runtime(String)
    case timeout
    case invalidResult
    var errorDescription: String? {
        switch self {
        case .syntax(let m): return "Syntax error: \(m)"
        case .runtime(let m): return "Runtime error: \(m)"
        case .timeout: return "Script timed out (2s limit)"
        case .invalidResult: return "Script returned an invalid value"
        }
    }
}

/// Runs user JavaScript hooks (request / response) with a hard timeout.
final class JSEngine {
    private static let queue = DispatchQueue(label: "com.flowlens.js", qos: .userInitiated)

    static let requestTemplate = """
    {
      "method": "GET",
      "url": "https://api.example.com/v1/items?page=2",
      "headers": { "Accept": "application/json", "Authorization": "Bearer TOKEN" },
      "body": ""
    }
    """

    static func run(script: String, function: String, arguments: [[String: Any]], timeout: TimeInterval = 2.0) throws -> Any? {
        guard let argsData = try? JSONSerialization.data(withJSONObject: arguments, options: []),
              let argsJSON = String(data: argsData, encoding: .utf8) else { throw JSError.invalidResult }

        var result: Result<Any?, JSError>?
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()

        queue.async {
            let context = JSContext()
            var exceptionText: String?
            context?.exceptionHandler = { _, exception in
                exceptionText = exception?.toString() ?? "Unknown JS exception"
            }
            // Pure-JS helpers exposed to scripts (atob / btoa / replaceAll)
            context?.evaluateScript("""
            function __fl_replaceAll(str, find, replace) {
              if (!find) return str;
              return str.split(find).join(replace);
            }
            function btoa(str) {
              var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
              var out = '', i = 0;
              while (i < str.length) {
                var c1 = str.charCodeAt(i++) & 0xff;
                var has2 = i < str.length, c2 = has2 ? (str.charCodeAt(i++) & 0xff) : 0;
                var has3 = i < str.length, c3 = has3 ? (str.charCodeAt(i++) & 0xff) : 0;
                out += chars.charAt(c1 >> 2);
                out += chars.charAt(((c1 & 3) << 4) | (c2 >> 4));
                out += has2 ? chars.charAt(((c2 & 15) << 2) | (c3 >> 6)) : '=';
                out += has3 ? chars.charAt(c3 & 63) : '=';
              }
              return out;
            }
            function atob(s) {
              var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
              s = String(s).replace(/[^A-Za-z0-9+/=]/g, '');
              var out = '', i = 0;
              while (i < s.length) {
                var e1 = chars.indexOf(s.charAt(i++));
                var e2 = chars.indexOf(s.charAt(i++));
                var e3 = chars.indexOf(s.charAt(i++));
                var e4 = chars.indexOf(s.charAt(i++));
                if (e1 < 0 || e2 < 0) break;
                out += String.fromCharCode((e1 << 2) | (e2 >> 4));
                if (e3 >= 0 && e3 !== 64) out += String.fromCharCode(((e2 & 15) << 4) | (e3 >> 2));
                if (e4 >= 0 && e4 !== 64) out += String.fromCharCode(((e3 & 3) << 6) | e4);
              }
              return out;
            }
            """)
            let wrapper = """
            (function(){
              var __args = \(argsJSON);
              \(script)
              try {
                if (typeof \(function) !== 'function') {
                  return JSON.stringify({ __fl_error: '\(function) is not defined' });
                }
                var __out = \(function)(__args[0], __args[1]);
                if (__out === undefined || __out === null) return "";
                return JSON.stringify(__out);
              } catch (e) {
                return JSON.stringify({ __fl_error: String(e && e.message ? e.message : e) });
              }
            })()
            """
            let value = context?.evaluateScript(wrapper)
            if let ex = exceptionText {
                let cleaned = ex.replacingOccurrences(of: "TypeError: ", with: "")
                box.set(.failure(.runtime(cleaned)))
            } else if let str = value?.toString(), !str.isEmpty {
                if let data = str.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data, options: []),
                   let dict = obj as? [String: Any] {
                    if let err = dict["__fl_error"] as? String {
                        box.set(.failure(.runtime(err)))
                    } else {
                        box.set(.success(dict))
                    }
                } else {
                    box.set(.success(nil))
                }
            } else if value?.isUndefined == true || value?.isNull == true {
                box.set(.success(nil))
            } else {
                box.set(.success(nil))
            }
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw JSError.timeout
        }
        switch box.get() {
        case .failure(let e): throw e
        case .success(let v): return v
        case .none: throw JSError.invalidResult
        }
    }
}

final class ResultBox {
    private let lock = NSLock()
    private var value: Result<Any?, JSError>?
    func set(_ r: Result<Any?, JSError>) { lock.lock(); value = r; lock.unlock() }
    func get() -> Result<Any?, JSError>? { lock.lock(); defer { lock.unlock() }; return value }
}

extension JSEngine {
    /// Runs `onRequest(request)` and returns the modified request, or nil to keep the original.
    static func runRequestHook(script: String, request: [String: Any]) throws -> [String: Any]? {
        let result = try run(script: script, function: "onRequest", arguments: [request])
        if result is NSNull { return nil }
        return result as? [String: Any]
    }

    /// Runs `onResponse(request, response)` and returns the modified response.
    static func runResponseHook(script: String, request: [String: Any], response: [String: Any]) throws -> [String: Any]? {
        let result = try run(script: script, function: "onResponse", arguments: [request, response])
        return result as? [String: Any]
    }

    /// Validates a script on the background queue and returns an error message if invalid.
    static func validate(script: String) -> String? {
        // Syntax check: evaluate the script body wrapped as a function.
        var errorText: String?
        let sem = DispatchSemaphore(value: 0)
        let box = ResultBox()
        queue.async {
            let ctx = JSContext()
            ctx?.exceptionHandler = { _, ex in errorText = ex?.toString() }
            ctx?.evaluateScript("(function(){\n\(script)\n})")
            sem.signal()
        }
        sem.wait()
        return errorText
    }
}

/// Built-in snippets offered in the script editor.
enum Snippets {
    static let all: [(name: String, code: String)] = [
        ("Add header", """
        function onRequest(request) {
          request.headers['X-Debug'] = 'FlowLens';
          return request;
        }
        function onResponse(request, response) { return response; }
        """),
        ("Rewrite body text", """
        function onResponse(request, response) {
          if (response.body && response.body.indexOf('premium') !== -1) {
            response.body = response.body.replace('premium', 'premium-hacked');
          }
          return response;
        }
        function onRequest(request) { return request; }
        """),
        ("Change status code", """
        function onResponse(request, response) {
          response.status = 201;
          return response;
        }
        function onRequest(request) { return request; }
        """),
        ("Uppercase header", """
        function onRequest(request) {
          for (var k in request.headers) {
            if (k.toLowerCase() === 'user-agent') {
              request.headers[k] = request.headers[k].toUpperCase();
            }
          }
          return request;
        }
        function onResponse(request, response) { return response; }
        """),
        ("Drop tracking requests", """
        function onRequest(request) {
          if (request.url.indexOf('analytics') !== -1) { return null; }
          return request;
        }
        function onResponse(request, response) { return response; }
        """),
        ("Inject header on match", """
        function onRequest(request) {
          if (request.url.indexOf('/api/v2/') !== -1) {
            request.headers['X-Intercepted-By'] = 'FlowLens';
          }
          return request;
        }
        function onResponse(request, response) { return response; }
        """),
        ("Mock JSON response", """
        function onRequest(request) { return request; }
        function onResponse(request, response) {
          if (request.url.indexOf('/user/profile') !== -1) {
            response.status = 200;
            response.headers['Content-Type'] = 'application/json';
            response.body = JSON.stringify({ id: 1, name: 'Mock User', vip: true });
          }
          return response;
        }
        """),
    ]
}
