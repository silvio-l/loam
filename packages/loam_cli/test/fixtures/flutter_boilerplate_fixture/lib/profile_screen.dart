// Flutter widget boilerplate: every body below has a renamed twin in
// settings_screen.dart and is framework vocabulary only.
import 'package:flutter/material.dart';

/// Text-style factory.
TextStyle profileHeadline(BuildContext context) {
  final base = Theme.bodyOf(context);
  return TextStyle(
    fontSize: base.fontSize ?? 24,
    fontWeight: base.fontWeight ?? FontWeight.w700,
    color: base.color ?? const Color(0xFF202020),
    letterSpacing: base.letterSpacing ?? 0.5,
    height: base.height ?? 1.2,
  );
}

/// Controller set-up.
class ProfileFormState extends State<StatefulWidget> with TickerProvider {
  /// The nameController of the form.
  late TextEditingController nameController;

  /// The nameFocus of the form.
  late FocusNode nameFocus;

  /// The fadeController of the form.
  late AnimationController fadeController;

  /// The listController of the form.
  late ScrollController listController;

  @override
  void initState() {
    super.initState();
    nameController = TextEditingController();
    nameFocus = FocusNode();
    fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    listController = ScrollController(initialScrollOffset: 0);
    fadeController.forward();
  }
}

/// List tile with navigation.
Widget profileTile(BuildContext context, Widget page) {
  return ListTile(
    leading: const Icon(Icons.person),
    title: const Text('Profile'),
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
Widget profileVisibility(String? selected, void Function(String?) onChanged) {
  return Padding(
    padding: const EdgeInsets.all(8),
    child: Column(
      children: [
        RadioListTile<String>(
          value: 'public',
          groupValue: selected,
          onChanged: onChanged,
          title: const Text('Public'),
        ),
        RadioListTile<String>(
          value: 'private',
          groupValue: selected,
          onChanged: onChanged,
          title: const Text('Private'),
        ),
      ],
    ),
  );
}
