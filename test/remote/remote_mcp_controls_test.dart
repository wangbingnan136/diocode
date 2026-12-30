import 'dart:async';

import 'package:bao_remote/client.dart';
import 'package:baocode/kernel/claude_code/claude_code_transport.dart';
import 'package:baocode/remote/remote_plugin_host.dart';
import 'package:baocode/remote/ssh_host.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_harness.dart';

void main() {
  for (final remote in [false, true]) {
    test(
      'MCP form ownership, disconnect and callback validation (remote plugin: $remote)',
      () async {
        final link = await RemoteHarness.start();
        final remoteDataDir = link.dataDir;
        addTearDown(link.close);
        final hosts = SshHosts(
          connect: (target, {onProgress}) async =>
              SshConnection.over(target, link.client, ended: link.close),
        );
        final remoteHost = RemotePluginHost(
          hosts: hosts,
          dataDir: remoteDataDir.path,
          proxyEnvironment: (_) async => const {},
        );
        addTearDown(remoteHost.dispose);
        final ids = <String>[];
        link.server.peer.handlers[RemoteProtocol.pluginMcpOpen] = (params, _) {
          final p = params! as Map;
          ids.add(p['sessionId']! as String);
          return {'sessionId': ids.last, 'servers': []};
        };
        final first = remoteHost.createSessionBridge(
          remote ? 'dev' : 'wsl+Ubuntu',
          ClaudeLaunch(cwd: remoteDataDir.path, sdkServers: const ['internal']),
          forwardMcpLoopback: !remote,
        );
        final second = remoteHost.createSessionBridge(
          remote ? 'dev' : 'wsl+Ubuntu',
          ClaudeLaunch(cwd: remoteDataDir.path, approvesAll: true),
          forwardMcpLoopback: !remote,
        );
        addTearDown(first.close);
        addTearDown(second.close);
        final received = Completer<void>();
        final stopped = Completer<void>();
        first.mcpControls.ask = (server, params, cancelled) async {
          if (params['message'] == 'wait') {
            received.complete();
            await cancelled;
            stopped.complete();
            return {'action': 'cancel'};
          }
          return {
            'action': 'accept',
            'content': {'name': server},
          };
        };
        second.mcpControls.ask = (_, _, _) async => fail('unattended session');
        await first.loadMcpServers();
        await second.loadMcpServers();
        expect(ids, hasLength(2));
        Future<Object?> ask(
          String id,
          String server, [
          String message = 'ok',
        ]) => link.server.peer.request(RemoteProtocol.pluginMcpElicit, {
          'sessionId': id,
          'server': server,
          'params': {'message': message},
        });
        expect(await ask(ids.first, 'db'), {
          'action': 'accept',
          'content': {'name': 'db'},
        });
        expect(await ask(ids.last, 'db'), {'action': 'cancel'});
        expect(await ask(ids.first, 'internal'), {'action': 'cancel'});
        expect(await ask('unrelated', 'db'), {'action': 'cancel'});
        link.server.peer.handlers[RemoteProtocol.pluginMcpAction] = (_, _) => {
          'found': true,
          'authUrl': 'https://example.test/oauth?redirect_uri=http://example.test:1234/callback',
        };
        await expectLater(
          first.mcpControls.action('mcp_authenticate', 'db', null),
          throwsFormatException,
        );
        await second.close();
        expect(await ask(ids.last, 'db'), {'action': 'cancel'});
        final request = ask(ids.first, 'db', 'wait');
        await received.future.timeout(const Duration(seconds: 3));
        link.client.peer.close();
        await stopped.future.timeout(const Duration(seconds: 3));
        await request.timeout(const Duration(seconds: 3));
      },
    );
  }
}
