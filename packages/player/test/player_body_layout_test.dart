import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:player/widgets/player_body_layout.dart';

const _cover = Key('cover');
const _progress = Key('progress');

/// Counts how often the cover's state is created, to prove that switching the
/// arrangement does not recreate it.
class _Cover extends StatefulWidget {
  static int created = 0;

  const _Cover();

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  @override
  void initState() {
    super.initState();
    _Cover.created++;
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(key: _cover, color: Colors.grey);
}

Widget _layout({required bool multiTrack}) {
  return PlayerBodyLayout(
    cover: const _Cover(),
    trackInfo: const Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Ein sehr langer Kapiteltitel, der ganz sicher auf zwei Zeilen '
            'umgebrochen werden muss, weil er nicht in eine passt',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Padding(padding: EdgeInsets.only(top: 4), child: Text('Track 1 of 12')),
      ],
    ),
    progress: Column(
      key: _progress,
      mainAxisSize: MainAxisSize.min,
      children: [
        Slider(value: 0.5, onChanged: (_) {}),
        const Text('1:02:03 / 2:34:56'),
      ],
    ),
    skipPrevious: multiTrack
        ? IconButton(
            icon: const Icon(Icons.skip_previous),
            iconSize: 36,
            onPressed: () {},
          )
        : null,
    skipNext: multiTrack
        ? IconButton(
            icon: const Icon(Icons.skip_next),
            iconSize: 36,
            onPressed: () {},
          )
        : null,
    playButton: IconButton(
      icon: const Icon(Icons.play_circle_filled),
      iconSize: 72,
      onPressed: () {},
    ),
  );
}

/// Pumps the layout into a body of exactly [size].
Future<void> _pump(
  WidgetTester tester,
  Size size, {
  double textScale = 1.0,
  bool multiTrack = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(body: _layout(multiTrack: multiTrack)),
        ),
      ),
    ),
  );
}

void _expectSideBySide(WidgetTester tester) {
  expect(
    tester.getRect(find.byKey(_cover)).right,
    lessThanOrEqualTo(tester.getRect(find.byKey(_progress)).left),
  );
}

void _expectStacked(WidgetTester tester) {
  expect(
    tester.getRect(find.byKey(_cover)).bottom,
    lessThanOrEqualTo(tester.getRect(find.byKey(_progress)).top),
  );
}

void main() {
  testWidgets('small phone in landscape: cover left of the controls', (
    tester,
  ) async {
    await _pump(tester, const Size(592, 280));

    expect(tester.takeException(), isNull);
    final cover = tester.getSize(find.byKey(_cover));
    expect(cover.width, greaterThanOrEqualTo(200));
    expect(cover.height, cover.width);
    _expectSideBySide(tester);
    // Everything fits without scrolling.
    expect(
      tester.getRect(find.byIcon(Icons.play_circle_filled)).bottom,
      lessThanOrEqualTo(280),
    );
  });

  testWidgets('large font scale in landscape does not overflow', (
    tester,
  ) async {
    await _pump(tester, const Size(592, 280), textScale: 2.0);

    expect(tester.takeException(), isNull);
    _expectSideBySide(tester);
  });

  testWidgets('tiny split-screen window does not overflow', (tester) async {
    await _pump(tester, const Size(360, 250));

    expect(tester.takeException(), isNull);
    _expectSideBySide(tester);
  });

  testWidgets('phone in portrait stays stacked', (tester) async {
    await _pump(tester, const Size(360, 560));

    expect(tester.takeException(), isNull);
    _expectStacked(tester);
  });

  testWidgets('tablet in landscape stays stacked', (tester) async {
    await _pump(tester, const Size(1280, 720));

    expect(tester.takeException(), isNull);
    _expectStacked(tester);
  });

  testWidgets('single-track item has no skip buttons', (tester) async {
    for (final size in const [Size(592, 280), Size(360, 560)]) {
      await _pump(tester, size, multiTrack: false);

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.skip_previous), findsNothing);
      expect(find.byIcon(Icons.skip_next), findsNothing);
    }
  });

  testWidgets('rotating keeps the cover state', (tester) async {
    _Cover.created = 0;
    await _pump(tester, const Size(360, 560));
    await _pump(tester, const Size(592, 280));
    _expectSideBySide(tester);
    await _pump(tester, const Size(360, 560));
    _expectStacked(tester);

    expect(tester.takeException(), isNull);
    expect(_Cover.created, 1);
  });
}
