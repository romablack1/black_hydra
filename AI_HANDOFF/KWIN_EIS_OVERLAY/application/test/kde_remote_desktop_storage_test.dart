import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/app_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late AppStorage storage;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('black-hydra-eis-vault-');
    storage = AppStorage(baseDirectory: directory);
    await storage.initialize();
  });

  tearDown(() async {
    storage.dispose();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('restore token is encrypted, atomically persisted and survives unlock', () async {
    await storage.createPin('test-eis-vault-123');
    const first = 'portal-restore-token-one';
    const rotated = 'portal-restore-token-two';

    await storage.saveKdeRemoteDesktopRestoreToken(first);
    expect(await storage.readKdeRemoteDesktopRestoreToken(), first);

    final vaultFile = File('${directory.path}${Platform.pathSeparator}vault.json');
    final vaultText = await vaultFile.readAsString();
    expect(vaultText, isNot(contains(first)));

    await storage.saveKdeRemoteDesktopRestoreToken(rotated);
    expect(await storage.readKdeRemoteDesktopRestoreToken(), rotated);

    storage.lock();
    expect(storage.isUnlocked, isFalse);

    final reloaded = AppStorage(baseDirectory: directory);
    await reloaded.initialize();
    expect(await reloaded.unlock('test-eis-vault-123'), isTrue);
    expect(await reloaded.readKdeRemoteDesktopRestoreToken(), rotated);
    reloaded.dispose();
  });

  test('invalid token does not replace the previously saved token', () async {
    await storage.createPin('test-eis-vault-123');
    await storage.saveKdeRemoteDesktopRestoreToken('valid-token-previous');

    await expectLater(
      storage.saveKdeRemoteDesktopRestoreToken('bad\ntoken'),
      throwsArgumentError,
    );
    expect(
      await storage.readKdeRemoteDesktopRestoreToken(),
      'valid-token-previous',
    );
  });

  test('restore token cannot be read while vault is locked', () async {
    await storage.createPin('test-eis-vault-123');
    await storage.saveKdeRemoteDesktopRestoreToken('valid-token-previous');
    storage.lock();
    await expectLater(
      storage.readKdeRemoteDesktopRestoreToken(),
      throwsStateError,
    );
  });
}
