enum SyncDirection {
  localToRemoteSync,
  remoteToLocalSync,
  localToRemoteCopy,
  remoteToLocalCopy;

  bool get isRemoteToLocal =>
      this == SyncDirection.remoteToLocalSync ||
      this == SyncDirection.remoteToLocalCopy;

  bool get deletesExtras =>
      this == SyncDirection.localToRemoteSync ||
      this == SyncDirection.remoteToLocalSync;
}
