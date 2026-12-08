import 'package:flutter/material.dart';

import 'pages/home_page.dart';
import 'theme/puar_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PuarDropApp());
}

/// Puar 局域网快传手机端应用入口。
class PuarDropApp extends StatelessWidget {
  const PuarDropApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Puar 快传',
      debugShowCheckedModeBanner: false,
      theme: PuarTheme.light(),
      darkTheme: PuarTheme.dark(),
      themeMode: ThemeMode.system,
      home: const HomePage(),
    );
  }
}
