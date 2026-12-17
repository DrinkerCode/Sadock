import "package:flutter/material.dart";

/// Sadock SCI 论文风主题
/// 暖纸底色 + 陶土 / 鼠尾草 / 蓝灰状态色，不使用渐变。

class SadockTheme {
  SadockTheme._();

  // ===== 纸面与面板 =====
  static const Color bgPrimary = Color(0xFFF4EDD8);
  static const Color bgGradient = Color(0xFFEDE4CE);
  static const Color bgCard = Color(0xFFFBF7EA);
  static const Color bgOverlay = Color(0xFFE9E0CC);

  // ===== 主强调色（陶土） =====
  static const Color arcReactor = Color(0xFFB0674F);
  static const Color arcGlow = Color(0xFFC67A5F);
  static const Color arcDeep = Color(0xFF8E5540);

  // ===== 辅助状态色 =====
  static const Color thinking = Color(0xFF719672);
  static const Color listening = Color(0xFF4F7A9C);
  static const Color warning = Color(0xFFB0823C);
  static const Color error = Color(0xFFA34B43);

  // ===== 文字系统 =====
  static const Color textPrimary = Color(0xFF3A3128);
  static const Color textSecondary = Color(0xFF7C6F5E);
  static const Color textDisabled = Color(0xFFA99988);
  static const Color onAccent = Color(0xFFFFF9EF);

  // ===== 全局主题 =====
  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: bgPrimary,
      colorScheme: const ColorScheme.light(
        primary: arcReactor,
        secondary: thinking,
        surface: bgCard,
        error: error,
        onPrimary: onAccent,
        onSecondary: onAccent,
        onSurface: textPrimary,
        onError: onAccent,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: bgCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0x3DB0674F), width: 0.5),
        ),
      ),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(
          color: textPrimary,
          fontSize: 28,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        headlineMedium: TextStyle(
          color: textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        bodyLarge: TextStyle(
          color: textSecondary,
          fontSize: 16,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
        ),
        bodyMedium: TextStyle(
          color: textSecondary,
          fontSize: 14,
          letterSpacing: 0,
        ),
        labelSmall: TextStyle(
          color: textDisabled,
          fontSize: 12,
          letterSpacing: 0,
        ),
      ),
    );
  }

  /// 纯色面板装饰
  static BoxDecoration glassCard({double radius = 10, double blur = 8}) {
    return BoxDecoration(
      color: bgCard,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x3DB0674F), width: 0.6),
      boxShadow: [
        BoxShadow(
          color: const Color(0x1A3A3128),
          blurRadius: blur,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }
}
