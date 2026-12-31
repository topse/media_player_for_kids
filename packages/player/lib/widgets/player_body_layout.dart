import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Arranges the parts of the player page depending on the space the body gets.
///
/// Normally the parts are stacked, with the cover taking whatever height the
/// controls leave over. On a short landscape body (phones held sideways, small
/// split-screen windows) that leftover is (close to) zero and the cover would
/// vanish without any overflow error, so there the cover goes to the left and
/// the controls to the right.
///
/// Decided from the body constraints rather than the device orientation, so
/// split-screen windows are covered too.
class PlayerBodyLayout extends StatefulWidget {
  /// Landscape bodies lower than this use the side-by-side arrangement.
  static const double sideBySideMaxHeight = 480;

  final Widget cover;
  final Widget trackInfo;

  /// Slider and time text, without the skip buttons.
  final Widget progress;
  final Widget playButton;

  /// Null for single-track items.
  final Widget? skipPrevious;
  final Widget? skipNext;

  const PlayerBodyLayout({
    super.key,
    required this.cover,
    required this.trackInfo,
    required this.progress,
    required this.playButton,
    this.skipPrevious,
    this.skipNext,
  });

  @override
  State<PlayerBodyLayout> createState() => _PlayerBodyLayoutState();
}

class _PlayerBodyLayoutState extends State<PlayerBodyLayout> {
  // Both arrangements put these parts at different places in the tree. The
  // global keys move their state along on rotation: otherwise the cover would
  // be loaded again (spinner flash) and a slider drag in progress would be lost.
  final _coverKey = GlobalKey();
  final _progressKey = GlobalKey();

  Widget get _cover => KeyedSubtree(key: _coverKey, child: widget.cover);
  Widget get _progress =>
      KeyedSubtree(key: _progressKey, child: widget.progress);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide =
            constraints.maxWidth > constraints.maxHeight &&
            constraints.maxHeight < PlayerBodyLayout.sideBySideMaxHeight;
        return sideBySide ? _sideBySide() : _stacked();
      },
    );
  }

  Widget _stacked() {
    return Column(
      children: [
        // Cover image
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Center(child: AspectRatio(aspectRatio: 1.0, child: _cover)),
          ),
        ),

        // Track title
        widget.trackInfo,

        const SizedBox(height: 16),

        // Progress bar with skip buttons
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: Row(
            children: [
              ?widget.skipPrevious,
              Expanded(child: _progress),
              ?widget.skipNext,
            ],
          ),
        ),

        // Play/pause button
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 32.0),
            child: widget.playButton,
          ),
        ),
      ],
    );
  }

  Widget _sideBySide() {
    // Also keeps clear of a side navigation bar or a notch.
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const coverPadding = 16.0;
          final coverSide = math.max(
            0.0,
            math.min(
              constraints.maxHeight - 2 * coverPadding,
              constraints.maxWidth * 0.45,
            ),
          );
          return Row(
            children: [
              Padding(
                padding: const EdgeInsets.all(coverPadding),
                child: SizedBox.square(dimension: coverSide, child: _cover),
              ),
              Expanded(
                child: Center(
                  // Fallback for large font scales and tiny windows.
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        widget.trackInfo,
                        const SizedBox(height: 16),
                        _progress,
                        // The skip buttons sit beside the play button here;
                        // beside the slider they would leave a very short track.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ?widget.skipPrevious,
                              widget.playButton,
                              ?widget.skipNext,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
