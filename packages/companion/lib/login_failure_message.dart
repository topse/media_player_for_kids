import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:shared/shared.dart';

/// Logs in, ending a session first that would make `login` refuse: also one
/// that lost the network after it was opened.
Future<LoginResult?> loginAfresh(
  HttpDartCouchServer server,
  String url,
  String username,
  String password,
) async {
  final state = server.connectionState.value;
  if (state == DartCouchConnectionState.connected ||
      state == DartCouchConnectionState.connectedButNetworkError ||
      state == DartCouchConnectionState.loggingIn) {
    await server.logout();
  }
  return server.login(url, username, password);
}

/// The message for a login that did not succeed, `null` for a successful one
/// and for one ended by a logout. [result] is what `login` returned; `null`
/// means the server gave no answer.
String? loginFailureMessage(SharedL10n l10n, LoginResult? result) {
  if (result == null) return l10n.loginFailedNetwork;
  if (result.success || result.cancelled) return null;

  final unsupported = result.unsupportedServer;
  if (unsupported != null) {
    return l10n.loginFailedUnsupportedServer(
      unsupported.found,
      unsupported.required,
    );
  }
  if (result.statusCode == CouchDbStatusCodes.unauthorized) {
    return l10n.loginFailedCredentials;
  }
  return l10n.loginFailedWithReason(result.errorMsg ?? result.statusCode.name);
}
