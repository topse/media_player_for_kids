/// The per-login part of the app bootstrap (`DbStateProxyWidget.onLogin`).
///
/// It runs for every new login and again on "Retry" after it has thrown, so
/// every step has to be repeatable.
library;

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_it/watch_it.dart';

import 'device_profile_gate.dart';
import 'play_position_service.dart';

/// Registers [DartCouchDb] and [DocStore] for the database [openDb] returns
/// and starts the per-device services if the device profile is complete.
///
/// Services of an earlier login are disposed when the database is another one.
/// Throws when there is no database, so that the error screen offers a retry.
///
/// Serialised with every other start of the services (see
/// [serialiseDbServices]): a new login can arrive while services are loading,
/// and it must not dispose them under their feet.
Future<void> bootstrapLogin(Future<DartCouchDb?> Function() openDb) =>
    serialiseDbServices(() => _bootstrap(openDb));

Future<void> _bootstrap(Future<DartCouchDb?> Function() openDb) async {
  final db = await openDb();
  if (db == null) {
    _unregisterDbServices();
    throw StateError('The user database is not available');
  }

  if (!di.isRegistered<DartCouchDb>() || !identical(di<DartCouchDb>(), db)) {
    _unregisterDbServices();
    di.registerSingleton<DartCouchDb>(db);
    // Central per-document store backing PlayPositionService and
    // HearingStatsService (rev-safe, coalesced writes).
    di.registerSingleton<DocStore>(DocStore(CouchDocDb(db)));
  }

  // Device profile: if this device has a complete one, start the per-device
  // services right away. Otherwise DeviceProfileGate lets the parent choose
  // and ProfileSyncGate starts them once an adopted profile's docs have
  // arrived.
  if (deviceProfileReady()) {
    await startDeviceServices(
      di<SharedPreferencesWithCache>().getString(kDeviceUuidPrefKey)!,
    );
  }
}

/// Disposes and unregisters everything bound to the registered database.
/// `HearingStatsService` stays registered; its `init` rebinds it.
void _unregisterDbServices() {
  if (di.isRegistered<PlayPositionService>()) {
    di<PlayPositionService>().dispose();
    di.unregister<PlayPositionService>();
  }
  if (di.isRegistered<DocStore>()) {
    di<DocStore>().dispose();
    di.unregister<DocStore>();
  }
  if (di.isRegistered<DartCouchDb>()) {
    di.unregister<DartCouchDb>();
  }
}
