import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/core/storage.dart';
import 'package:hermes_mobile/models/chat_message.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migrates stored profile credentials and deletes removed profile tokens',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'hermes_gateway_profiles': jsonEncode([
        {
          'id': 'home',
          'name': 'Home',
          'serverUrl': 'https://home.example.test',
          'token': 'sample-token'
        },
      ]),
    });
    final storage = HermesStorage();
    final prefs = await SharedPreferences.getInstance();
    final profiles = await storage.getGatewayProfiles();
    expect(profiles.single.token, 'sample-token');
    expect(prefs.getString('hermes_gateway_profiles'),
        isNot(contains('sample-token')));
    expect((await storage.getGatewayProfiles()).single.token, 'sample-token');
    await storage.saveGatewayProfiles([]);
    expect(
        await const FlutterSecureStorage()
            .read(key: 'hermes_profile_token_home'),
        isNull);
  });

  test('isolates the same session ID across gateway and credential changes',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final storage = HermesStorage();
    final home = gatewayStorageScope('https://home.example.test/', 'account-a');
    final other = gatewayStorageScope('https://home.example.test', 'account-b');
    expect(home, gatewayStorageScope('https://home.example.test', 'account-a'));
    await storage.saveDraft(home, 'same', 'private draft');
    await storage.saveCachedSessionMessages(
        home, 'same', [ChatMessage.user('home only')]);
    await storage.saveLastSessionId(home, 'same');
    await storage.saveOpenTabSessionIds(home, ['same']);
    expect(await storage.loadDraft(other, 'same'), isNull);
    expect(await storage.getCachedSessionMessages(other, 'same'), isEmpty);
    expect(await storage.getLastSessionId(other), isNull);
    expect(await storage.getOpenTabSessionIds(other), isEmpty);
    expect(await storage.loadDraft(home, 'same'), 'private draft');
    expect(
        (await storage.getCachedSessionMessages(home, 'same')).single.content,
        'home only');
  });

  test('uses HTTPS for bare addresses and preserves explicit LAN HTTP', () {
    expect(
        normalizeGatewayUrl('example.test:9119'), 'https://example.test:9119');
    expect(normalizeGatewayUrl('http://192.168.1.2:9119/'),
        'http://192.168.1.2:9119');
    expect(() => normalizeGatewayUrl('https://user@example.test'),
        throwsFormatException);
  });
}
