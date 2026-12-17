import "package:flutter/material.dart";
import "core/theme/sadock_theme.dart";
import "features/home/home_screen.dart";
import "services/background_service.dart";

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await configureSadockBackgroundService();
  runApp(const SadockApp());
}

class SadockApp extends StatelessWidget {
  const SadockApp({
    super.key,
    this.enableNetwork = true,
    this.enableVoice = true,
  });

  final bool enableNetwork;
  final bool enableVoice;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Sadock",
      debugShowCheckedModeBanner: false,
      theme: SadockTheme.lightTheme,
      home: HomeScreen(enableNetwork: enableNetwork, enableVoice: enableVoice),
    );
  }
}
