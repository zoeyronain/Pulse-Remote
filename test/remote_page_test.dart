import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:pulse_remote/remote/remote_session.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/remote_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('setup form saves the token and Website Name, then offers Connect', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final s = RemoteSession(poster: (_, _) async => {}, connector: (_) async => throw StateError('unused'));
    await tester.runAsync(s.load);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(theme: MotorControlTheme.dark(), home: const RemotePage()),
      ),
    );
    expect(find.text('Lovense developer settings'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Developer token'), 'secret');
    await tester.enterText(find.widgetWithText(TextField, 'Website Name'), 'My Site');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(s.isSetUp, isTrue);
    expect(await const FlutterSecureStorage().read(key: 'lovense_developer_token'), 'secret');
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
  });
}
