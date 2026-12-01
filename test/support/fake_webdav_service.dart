import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/webdav_client.dart';
import 'package:qbackup/data/webdav/webdav_remote_service.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';

import 'fake_credential_store.dart';

class FakeWebDavRemoteService extends WebDavRemoteService {
  FakeWebDavRemoteService() : super(InMemoryCredentialStore());

  RemoteCapabilities result = const RemoteCapabilities(canWrite: true);
  AppError? error;
  WebDavConfig? lastProbed;

  @override
  Future<RemoteCapabilities> probeDirect(WebDavConfig config) async {
    lastProbed = config;
    final failure = error;
    if (failure != null) throw failure;
    return result;
  }
}
