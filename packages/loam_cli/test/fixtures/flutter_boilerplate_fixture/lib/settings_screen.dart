// Flutter widget boilerplate: every body below has a renamed twin in
// profile_screen.dart and is framework vocabulary only.
import 'package:flutter/material.dart';

/// Text-style factory.
TextStyle settingsHeadline(BuildContext context) {
  final base = Theme.bodyOf(context);
  return TextStyle(
    fontSize: base.fontSize ?? 24,
    fontWeight: base.fontWeight ?? FontWeight.w700,
    color: base.color ?? const Color(0xFF101010),
    letterSpacing: base.letterSpacing ?? 0.5,
    height: base.height ?? 1.2,
  );
}

/// Controller set-up.
class SettingsFormState extends State<StatefulWidget> with TickerProvider {
  /// The searchController of the form.
  late TextEditingController searchController;

  /// The searchFocus of the form.
  late FocusNode searchFocus;

  /// The slideController of the form.
  late AnimationController slideController;

  /// The pageController of the form.
  late ScrollController pageController;

  @override
  void initState() {
    super.initState();
    searchController = TextEditingController();
    searchFocus = FocusNode();
    slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    pageController = ScrollController(initialScrollOffset: 0);
    slideController.forward();
  }
}

/// List tile with navigation.
Widget settingsTile(BuildContext context, Widget page) {
  return ListTile(
    leading: const Icon(Icons.person),
    title: const Text('Settings'),
    subtitle: Text('Edit', style: Theme.bodyOf(context)),
    trailing: const Icon(Icons.chevronRight),
    onTap: () {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (ctx) => page));
    },
  );
}

/// Radio group.
Widget settingsTheme(String? selected, void Function(String?) onChanged) {
  return Padding(
    padding: const EdgeInsets.all(8),
    child: Column(
      children: [
        RadioListTile<String>(
          value: 'light',
          groupValue: selected,
          onChanged: onChanged,
          title: const Text('Light'),
        ),
        RadioListTile<String>(
          value: 'dark',
          groupValue: selected,
          onChanged: onChanged,
          title: const Text('Dark'),
        ),
      ],
    ),
  );
}
