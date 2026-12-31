import 'package:material_ui/material_ui.dart';

/// Closes the route of [context] together with everything lying on top of it
/// (admin page, dialog, bottom sheet, menu). A plain `pop` would close the
/// topmost of those and leave the page standing.
///
/// Does nothing when the route is already closing.
void closeOwnRoute(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  Navigator.of(context)
    ..popUntil((r) => r == route)
    ..pop();
}
