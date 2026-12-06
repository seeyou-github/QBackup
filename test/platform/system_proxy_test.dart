import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/system_proxy.dart';

void main() {
  group('SystemProxy.findProxyFor', () {
    test('全局代理：http 与 https 走同一个端点', () {
      const proxy = SystemProxy(enabled: true, server: '127.0.0.1:7890');
      expect(proxy.active, isTrue);
      expect(proxy.endpoint, '127.0.0.1:7890');
      expect(
        proxy.findProxyFor(Uri.parse('http://nas.lan/dav')),
        'PROXY 127.0.0.1:7890',
      );
      expect(
        proxy.findProxyFor(Uri.parse('https://nas.example.com/dav')),
        'PROXY 127.0.0.1:7890',
      );
    });

    test('分协议：按请求 scheme 选端点', () {
      const proxy = SystemProxy(
        enabled: true,
        server: 'http=10.0.0.1:8080;https=10.0.0.2:8443',
      );
      expect(proxy.findProxyFor(Uri.parse('http://a/')), 'PROXY 10.0.0.1:8080');
      expect(
        proxy.findProxyFor(Uri.parse('https://a/')),
        'PROXY 10.0.0.2:8443',
      );
      // 只配了 http 的服务器，https 退回复用 http 端点（CONNECT 隧道）。
      const onlyHttp = SystemProxy(enabled: true, server: 'http=10.0.0.1:8080');
      expect(
        onlyHttp.findProxyFor(Uri.parse('https://a/')),
        'PROXY 10.0.0.1:8080',
      );
    });

    test('只有 socks 条目时用不了：直连', () {
      const proxy = SystemProxy(enabled: true, server: 'socks=127.0.0.1:1080');
      expect(proxy.active, isFalse);
      expect(proxy.findProxyFor(Uri.parse('https://a/')), 'DIRECT');
    });

    test('开关关掉就直连', () {
      const proxy = SystemProxy(enabled: false, server: '127.0.0.1:7890');
      expect(proxy.findProxyFor(Uri.parse('http://a/')), 'DIRECT');
    });

    test('PAC 只记录不生效', () {
      const proxy = SystemProxy(
        enabled: false,
        autoConfigUrl: 'http://pac.example.com/proxy.pac',
      );
      expect(proxy.active, isFalse);
      expect(proxy.findProxyFor(Uri.parse('http://a/')), 'DIRECT');
    });
  });

  group('SystemProxy.isBypassed', () {
    const proxy = SystemProxy(
      enabled: true,
      server: '127.0.0.1:7890',
      bypass: 'localhost;127.*;*.corp.example.com;<local>',
    );

    test('精确、通配、本地地址都直连', () {
      expect(proxy.findProxyFor(Uri.parse('http://localhost/dav')), 'DIRECT');
      expect(proxy.findProxyFor(Uri.parse('http://127.0.0.1:8080/')), 'DIRECT');
      expect(
        proxy.findProxyFor(Uri.parse('https://a.corp.example.com/dav')),
        'DIRECT',
      );
      // <local>：主机名不带点就当本地。
      expect(proxy.findProxyFor(Uri.parse('http://nas/dav')), 'DIRECT');
    });

    test('不在绕过列表里的照常走代理', () {
      expect(
        proxy.findProxyFor(Uri.parse('https://nas.example.com/dav')),
        'PROXY 127.0.0.1:7890',
      );
    });
  });

  test('本机地址永远直连，即便系统代理没配绕过', () {
    const proxy = SystemProxy(enabled: true, server: '127.0.0.1:7890');
    for (final url in [
      'http://127.0.0.1:8080/dav',
      'http://localhost/dav',
      'http://[::1]:8080/dav',
    ]) {
      expect(proxy.findProxyFor(Uri.parse(url)), 'DIRECT', reason: url);
    }
  });

  group('SystemProxyReader', () {
    test('缓存窗口内不重复读，refresh 强制重新读', () {
      var calls = 0;
      var now = DateTime.utc(2026, 12, 6, 8);
      final reader = SystemProxyReader(
        readPlatform: () {
          calls++;
          return const SystemProxy(enabled: true, server: '10.0.0.1:8080');
        },
        now: () => now,
      );

      expect(reader.read().endpoint, '10.0.0.1:8080');
      reader.read();
      expect(calls, 1);

      now = now.add(const Duration(seconds: 2));
      expect(reader.read().endpoint, '10.0.0.1:8080');
      expect(calls, 2);

      reader.read(refresh: true);
      expect(calls, 3);
    });

    test('读取抛异常退回直连', () {
      final reader = SystemProxyReader(
        readPlatform: () => throw StateError('boom'),
      );
      final proxy = reader.read();
      expect(proxy.enabled, isFalse);
      expect(proxy.findProxyFor(Uri.parse('http://a/')), 'DIRECT');
    });
  });
}
