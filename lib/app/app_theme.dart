// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

const Color _seedColor = Color(0xFF3A6B5C);

ThemeData buildLightTheme() {
  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: _seedColor),
  );
}

ThemeData buildDarkTheme() {
  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.dark,
    ),
  );
}

/// 护眼主题：暖米色纸面，深棕色文字。
ThemeData buildSepiaTheme() {
  const background = Color(0xFFF6EDD9);
  const foreground = Color(0xFF3B2F20);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF8A6A3B))
      .copyWith(surface: background, onSurface: foreground);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: foreground,
      elevation: 0,
    ),
  );
}
