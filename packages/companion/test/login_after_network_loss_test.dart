import 'dart:convert';
import 'dart:io';

import 'package:dart_couch_widgets/dart_couch.dart' hide Directory;
import 'package:flutter_test/flutter_test.dart';

import 'package:media_player_for_kids_companion/login_failure_message.dart';

/// Enough of a CouchDB to log in; a database request is cut off.
Future<HttpServer> _fakeCouch() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final path = request.uri.path;
    final response = request.response;
    if (path != '/' && path != '/_session') {
      (await response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    if (request.method == 'POST') {
      response.headers.add('set-cookie', 'AuthSession=abc; Path=/');
    }
    response.headers.contentType = ContentType.json;
    response.write(
      jsonEncode(
        path == '/'
            ? {'couchdb': 'Welcome', 'version': '3.5.0'}
            : {'ok': true, 'name': 'kid', 'roles': <String>[]},
      ),
    );
    await response.close();
  });
  return server;
}

void main() {
  test('a login after the network was lost is possible again', () async {
    final couch = await _fakeCouch();
    final server = HttpDartCouchServer();
    addTearDown(() async {
      await server.dispose();
      await couch.close(force: true);
    });
    final url = 'http://127.0.0.1:${couch.port}';

    expect((await loginAfresh(server, url, 'kid', 'secret'))?.success, isTrue);
    await expectLater(server.db('userdb-x'), throwsA(anything));
    expect(
      server.connectionState.value,
      DartCouchConnectionState.connectedButNetworkError,
    );

    expect((await loginAfresh(server, url, 'kid', 'secret'))?.success, isTrue);
  });
}
