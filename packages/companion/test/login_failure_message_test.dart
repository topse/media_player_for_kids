import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared/shared.dart';

import 'package:media_player_for_kids_companion/login_failure_message.dart';

LoginResult _refused(
  CouchDbStatusCodes status, {
  String? errorMsg,
  bool cancelled = false,
  UnsupportedCouchDbVersionException? unsupported,
}) => LoginResult(
  statusCode: status,
  errorMsg: errorMsg,
  success: false,
  cancelled: cancelled,
  unsupportedServer: unsupported,
);

void main() {
  final en = lookupSharedL10n(const Locale('en'));
  String? msg(LoginResult? result) => loginFailureMessage(en, result);

  test('no answer is a network error', () {
    expect(msg(null), contains('Network error'));
  });

  test('success and a cancelled login have no message', () {
    expect(
      msg(
        LoginResult(statusCode: CouchDbStatusCodes.ok, success: true),
      ),
      isNull,
    );
    expect(
      msg(
        _refused(CouchDbStatusCodes.unknown, cancelled: true),
      ),
      isNull,
    );
  });

  test('an unsupported server names found and required version', () {
    final message = msg(
      _refused(
        CouchDbStatusCodes.unknown,
        unsupported: const UnsupportedCouchDbVersionException('3.3.3'),
      ),
    )!;
    expect(message, contains('3.3.3'));
    expect(message, contains('3.5.0'));
  });

  test('only unauthorized blames the credentials', () {
    expect(
      msg(_refused(CouchDbStatusCodes.unauthorized)),
      contains('credentials'),
    );
    expect(
      msg(
        _refused(CouchDbStatusCodes.forbidden, errorMsg: 'account locked'),
      ),
      'Login failed: account locked',
    );
  });

  test('the messages are localized', () {
    final de = lookupSharedL10n(const Locale('de'));
    expect(loginFailureMessage(de, null), contains('Netzwerkfehler'));
    final unsupported = loginFailureMessage(
      de,
      _refused(
        CouchDbStatusCodes.unknown,
        unsupported: const UnsupportedCouchDbVersionException('3.3.3'),
      ),
    )!;
    expect(unsupported, contains('CouchDB 3.3.3'));
    expect(unsupported, contains('3.5.0 oder neuer'));
  });
}
