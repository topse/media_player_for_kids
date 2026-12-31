import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:player/replication_error.dart';

ReplicationProgress _progress(ReplicationState state, {Object? error}) =>
    ReplicationProgress(state: state, error: error);

void main() {
  test('a disk error behind a retry is a failure', () {
    expect(
      isReplicationFailure(
        _progress(
          ReplicationState.waitingForNetwork,
          error: StateError('database or disk is full'),
        ),
      ),
      isTrue,
    );
  });

  test('a network failure is not', () {
    expect(
      isReplicationFailure(
        _progress(
          ReplicationState.waitingForNetwork,
          error: NetworkFailure('offline'),
        ),
      ),
      isFalse,
    );
  });

  test('the error state is, also without a cause', () {
    expect(isReplicationFailure(_progress(ReplicationState.error)), isTrue);
  });

  test('no error is not', () {
    expect(
      isReplicationFailure(_progress(ReplicationState.waitingForNetwork)),
      isFalse,
    );
    expect(isReplicationFailure(_progress(ReplicationState.syncing)), isFalse);
  });
}
