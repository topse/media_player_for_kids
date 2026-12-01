import 'package:material_ui/material_ui.dart';
import 'package:player/admin/admin_override_service.dart';
import 'package:shared/shared.dart' show SharedL10n;
import 'package:watch_it/watch_it.dart';

/// Orange-bordered admin card with the emergency override checkboxes.
///
/// Toggles [AdminOverrideService.ignoreConstraints] (bypasses all hearing
/// constraints) and [AdminOverrideService.ignoreDateSettings] (bypasses the
/// `fromDateTime`/`toDateTime` visibility). Shown on the main admin settings
/// page.
class EmergencyOverrideCard extends StatelessWidget {
  const EmergencyOverrideCard({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = SharedL10n.of(context);
    return ListenableBuilder(
      listenable: di<AdminOverrideService>(),
      builder: (context, _) {
        final overrides = di<AdminOverrideService>();
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Colors.orange, width: 2),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.warning_amber, color: Colors.orange),
                    const SizedBox(width: 8),
                    Text(
                      l10n.audioDeviceEmergencyTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                    l10n.audioDeviceEmergencyHelper,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  CheckboxListTile(
                    title: Text(l10n.audioDeviceIgnoreConstraints),
                    subtitle: Text(l10n.audioDeviceIgnoreConstraintsSub),
                    value: overrides.ignoreConstraints,
                    onChanged: (v) =>
                        overrides.setIgnoreConstraints(v ?? false),
                    activeColor: Colors.orange,
                  ),
                  CheckboxListTile(
                    title: Text(l10n.audioDeviceIgnoreDates),
                    subtitle: Text(l10n.audioDeviceIgnoreDatesSub),
                    value: overrides.ignoreDateSettings,
                    onChanged: (v) =>
                        overrides.setIgnoreDateSettings(v ?? false),
                    activeColor: Colors.orange,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
