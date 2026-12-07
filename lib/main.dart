import 'package:flutter/material.dart';
import 'core/storage.dart';
import 'core/theme.dart';
import 'services/hermes_gateway_service.dart';
import 'ui/chat/chat_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = HermesStorage();
  final config = await storage.loadConfig();
  final themeMode = await storage.loadThemeMode();

  final gatewayService = HermesGatewayService(
    serverUrl: config.serverUrl,
    token: config.token,
  );

  runApp(HermesMobileApp(
      gatewayService: gatewayService, initialThemeMode: themeMode));
}

class HermesMobileApp extends StatefulWidget {
  final HermesGatewayService gatewayService;
  final ThemeMode initialThemeMode;

  const HermesMobileApp({
    super.key,
    required this.gatewayService,
    this.initialThemeMode = ThemeMode.dark,
  });

  @override
  State<HermesMobileApp> createState() => _HermesMobileAppState();
}

class _HermesMobileAppState extends State<HermesMobileApp> {
  late ThemeMode _mode = widget.initialThemeMode;

  Future<void> _changeThemeMode(ThemeMode mode) async {
    if (mode == _mode) return;
    await HermesStorage().saveThemeMode(mode);
    if (mounted) setState(() => _mode = mode);
  }

  @override
  Widget build(BuildContext context) {
    return HermesAppearance(
      mode: _mode,
      onChanged: _changeThemeMode,
      child: MaterialApp(
        title: 'Hermes Agent',
        debugShowCheckedModeBanner: false,
        theme: HermesTheme.lightTheme,
        darkTheme: HermesTheme.darkTheme,
        themeMode: _mode,
        home: ChatScreen(gatewayService: widget.gatewayService),
      ),
    );
  }
}
