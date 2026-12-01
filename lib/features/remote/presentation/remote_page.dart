import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../l10n/generated/app_localizations.dart';

class RemotePage extends StatelessWidget {
  const RemotePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return EmptyState(
      icon: Icons.cloud_outlined,
      title: l10n.remoteEmptyTitle,
      body: l10n.remoteEmptyBody,
    );
  }
}
