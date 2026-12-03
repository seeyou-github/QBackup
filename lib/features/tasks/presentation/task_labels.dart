import 'package:material_ui/material_ui.dart';

import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';

String directionLabel(AppLocalizations l10n, SyncDirection direction) =>
    switch (direction) {
      SyncDirection.localToRemoteSync => l10n.directionLocalToRemoteSync,
      SyncDirection.remoteToLocalSync => l10n.directionRemoteToLocalSync,
      SyncDirection.localToRemoteCopy => l10n.directionLocalToRemoteCopy,
      SyncDirection.remoteToLocalCopy => l10n.directionRemoteToLocalCopy,
    };

String modeLabel(AppLocalizations l10n, TransferMode mode) => switch (mode) {
  TransferMode.direct => l10n.modeDirect,
  TransferMode.compress => l10n.modeCompress,
};

String checksumLabel(AppLocalizations l10n, ChecksumPolicy policy) =>
    switch (policy) {
      ChecksumPolicy.size => l10n.checksumSize,
      ChecksumPolicy.md5 => l10n.checksumMd5,
      ChecksumPolicy.sha1 => l10n.checksumSha1,
      ChecksumPolicy.sha256 => l10n.checksumSha256,
    };

IconData directionIcon(SyncDirection direction) => switch (direction) {
  SyncDirection.localToRemoteSync ||
  SyncDirection.localToRemoteCopy => Icons.north_east,
  SyncDirection.remoteToLocalSync ||
  SyncDirection.remoteToLocalCopy => Icons.south_west,
};
