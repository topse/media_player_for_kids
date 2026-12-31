// The real MediaPlayerPage closing before it started to play: what the
// singletons still hold from earlier must not count for its item.

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:player/admin/admin_override_service.dart';
import 'package:player/audio_player_service.dart';
import 'package:player/media_player_page.dart';
import 'package:player/play_position_service.dart';
import 'package:shared/models/datatypes.dart' as models;
import 'package:shared/shared.dart' show SharedL10n, appLocalizationsDelegates;
import 'package:watch_it/watch_it.dart';

import 'support.dart';

/// A database without rules whose audio files are all missing.
class _Db implements OfflineFirstDb {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #get:
        return Future<CouchDocumentBase?>.value();
      case #useDoc:
        return const Stream<CouchDocumentBase?>.empty();
      case #useView:
        return const Stream<ViewResult?>.empty();
      case #getAttachmentAsReadonlyFile:
        return Future<String?>.value();
      case #replicationController:
        return _Replication();
    }
    return super.noSuchMethod(invocation);
  }
}

class _Replication implements ReplicationController {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #progress) {
      return DcValueNotifier(
        ReplicationProgress(state: ReplicationState.values.first),
      );
    }
    return super.noSuchMethod(invocation);
  }
}

/// For the server icon in the app bar.
class _Server implements OfflineFirstServer {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #unsupportedServer) {
      return DcValueNotifier<UnsupportedCouchDbVersionException?>(null);
    }
    if (invocation.memberName == #state) {
      return DcValueNotifier(OfflineFirstServerState.normalOnline);
    }
    return super.noSuchMethod(invocation);
  }
}

class _Player implements AudioPlayer {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #positionStream:
        return const Stream<Duration>.empty();
      case #position:
        return Duration.zero;
      case #currentIndex:
        return 0;
      case #playing:
        return false;
      case #processingState:
        return ProcessingState.idle;
      case #loopMode:
        return LoopMode.off;
    }
    return super.noSuchMethod(invocation);
  }
}

/// Stands in for the singleton, still holding the queue [tracks].
class _Audio implements AudioPlayerService {
  @override
  List<AudioTrack> tracks = const [];

  @override
  final AudioPlayer player = _Player();

  @override
  void Function()? onBeforeUserSeek;

  @override
  Future<void> stop() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

models.MediaItem _item(String id) => models.MediaItem(
  id: id,
  name: id,
  media: [
    models.MediaAttachment(
      attachmentId: '$id-track',
      fileName: '$id.mp3',
      durationMs: 600000,
    ),
  ],
  sortHint: 1,
  repeat: false,
  shuffle: false,
  showTrackCoverRatherThanItemCover: false,
  isAudioBook: true,
  isNew: true,
);

void main() {
  late FlakyStats stats;
  late FakeDocDb docs;
  late _Audio audio;

  setUp(() {
    stats = registerBasics();
    docs = FakeDocDb();
    audio = _Audio();
    di.registerSingleton<DartCouchDb>(_Db());
    di.registerSingleton<DartCouchServer>(_Server());
    di.registerSingleton<DocStore>(DocStore(docs));
    di.registerSingleton<AudioPlayerService>(audio);
    di.registerSingleton<AdminOverrideService>(AdminOverrideService());
    docs.docs['b'] = _item('b').copyWith(rev: '1-x');
  });

  tearDown(() async {
    di<DocStore>().dispose();
    await di.reset();
  });

  /// Hears [id] past the threshold, then opens B, whose file is missing.
  Future<void> hearThenOpenB(WidgetTester tester, String id) async {
    await stats.init('uuid-1');
    final positions = PlayPositionService();
    await positions.load('uuid-1');
    di.registerSingleton<PlayPositionService>(positions);
    stats.recordPlayStart(id, totalItemDurationMs: 600000, itemTitle: id);
    for (var s = 1; s <= 60; s++) {
      stats.onPositionUpdate(Duration(seconds: s), 0, true);
    }
    await stats.recordPlayStop(id);

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: SharedL10n.supportedLocales,
        home: Text('directory'),
      ),
    );
    final item = _item('b');
    Navigator.of(tester.element(find.text('directory'))).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            MediaPlayerPage(item: item, allDocuments: {'b': item}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MediaPlayerPage), findsNothing);
  }

  bool isNewB() => (docs.docs['b'] as models.MediaItem).isNew;

  testWidgets('what was heard of another title does not clear "new"', (
    tester,
  ) async {
    await hearThenOpenB(tester, 'a');

    expect(isNewB(), isTrue);
    expect(di<PlayPositionService>().getEntry('b'), isNull);
    stats.dispose();
  });

  testWidgets('a queue left from before writes no position', (tester) async {
    audio.tracks = [
      AudioTrack(
        id: 'b-track',
        title: 'b',
        source: AudioSource.file('b.mp3'),
      ),
    ];
    await hearThenOpenB(tester, 'b');

    expect(di<PlayPositionService>().getEntry('b'), isNull);
    expect(isNewB(), isTrue);
    stats.dispose();
  });
}
