import 'package:flutter/material.dart';

import 'net/controller_client.dart';
import 'ui/connect_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = PocketPadControllerClient();
  await client.initialize();
  runApp(PocketPadApp(client: client));
}

class PocketPadApp extends StatelessWidget {
  const PocketPadApp({super.key, required this.client});

  final PocketPadControllerClient client;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PocketPad',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF38BDF8),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0F17),
      ),
      home: ConnectScreen(client: client),
    );
  }
}
