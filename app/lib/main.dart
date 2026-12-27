import 'package:flutter/material.dart';

import 'features/tareas/presentation/tareas_page.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const GestionTareasApp());
}

class GestionTareasApp extends StatelessWidget {
  const GestionTareasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gestión de Tareas',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: AppTheme.dark(),
      home: const TareasPage(),
    );
  }
}
