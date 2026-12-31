import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:player/close_route.dart';

void main() {
  testWidgets('closes the page below an admin page, dialog and sheet', (
    tester,
  ) async {
    late BuildContext player;
    late BuildContext top;
    Widget page(String text, void Function(BuildContext) use) => Scaffold(
      body: Builder(
        builder: (context) {
          use(context);
          return Text(text);
        },
      ),
    );

    await tester.pumpWidget(MaterialApp(home: page('directory', (c) {})));
    Navigator.of(tester.element(find.text('directory'))).push(
      MaterialPageRoute<void>(
        builder: (_) => page('player', (c) => player = c),
      ),
    );
    await tester.pumpAndSettle();
    Navigator.of(player).push(
      MaterialPageRoute<void>(builder: (_) => page('admin', (c) => top = c)),
    );
    await tester.pumpAndSettle();
    showDialog<void>(
      context: top,
      builder: (_) => const AlertDialog(title: Text('dialog')),
    );
    await tester.pumpAndSettle();
    showModalBottomSheet<void>(
      context: top,
      builder: (_) => const Text('sheet'),
    );
    await tester.pumpAndSettle();

    closeOwnRoute(player);
    // A second call while it is closing must not close the directory.
    closeOwnRoute(player);
    await tester.pumpAndSettle();

    expect(find.text('directory'), findsOneWidget);
    for (final gone in ['player', 'admin', 'dialog', 'sheet']) {
      expect(find.text(gone), findsNothing);
    }
  });
}
