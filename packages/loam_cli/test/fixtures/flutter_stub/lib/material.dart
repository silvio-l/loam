/// Minimal stubs of Flutter material widgets for the `code-duplicates`
/// boilerplate-filter fixture: text styles, list tiles, navigation, radios
/// and controllers, the vocabulary of widget boilerplate.
library;

import 'framework.dart';

export 'framework.dart';

/// Stub of Flutter's `Widget`.
abstract class Widget {
  /// Creates a widget.
  const Widget();
}

/// Stub of Flutter's `StatelessWidget`.
abstract class StatelessWidget extends Widget {
  /// Creates the widget.
  const StatelessWidget();

  /// Builds the widget tree.
  Widget build(BuildContext context);
}

/// Stub of Flutter's `Color`.
class Color {
  /// Creates a color from an ARGB value.
  const Color(this.value);

  /// The ARGB value.
  final int value;
}

/// Stub of Flutter's `FontWeight`.
class FontWeight {
  const FontWeight._(this.value);

  /// The numeric weight.
  final int value;

  /// Regular.
  static const FontWeight w400 = FontWeight._(400);

  /// Bold.
  static const FontWeight w700 = FontWeight._(700);
}

/// Stub of Flutter's `TextStyle`.
class TextStyle {
  /// Creates a text style.
  const TextStyle({
    this.fontSize,
    this.fontWeight,
    this.color,
    this.letterSpacing,
    this.height,
  });

  /// Font size in logical pixels.
  final double? fontSize;

  /// Font weight.
  final FontWeight? fontWeight;

  /// Text color.
  final Color? color;

  /// Letter spacing.
  final double? letterSpacing;

  /// Line height factor.
  final double? height;
}

/// Stub of Flutter's `Theme` data accessor.
class Theme {
  /// The text theme of [context].
  static TextStyle bodyOf(BuildContext context) => const TextStyle();
}

/// Stub of Flutter's `Text`.
class Text extends Widget {
  /// Creates a text widget.
  const Text(this.data, {this.style});

  /// The text.
  final String data;

  /// The style.
  final TextStyle? style;
}

/// Stub of Flutter's `Icon`.
class Icon extends Widget {
  /// Creates an icon.
  const Icon(this.icon);

  /// The icon data.
  final Object icon;
}

/// Stub of Flutter's `Icons`.
abstract final class Icons {
  /// Chevron.
  static const Object chevronRight = 'chevron_right';

  /// Person.
  static const Object person = 'person';
}

/// Stub of Flutter's `ListTile`.
class ListTile extends Widget {
  /// Creates a list tile.
  const ListTile({
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  /// Leading widget.
  final Widget? leading;

  /// Title widget.
  final Widget? title;

  /// Subtitle widget.
  final Widget? subtitle;

  /// Trailing widget.
  final Widget? trailing;

  /// Tap callback.
  final void Function()? onTap;
}

/// Stub of Flutter's `Column`.
class Column extends Widget {
  /// Creates a column.
  const Column({this.children = const []});

  /// The children.
  final List<Widget> children;
}

/// Stub of Flutter's `Padding`.
class Padding extends Widget {
  /// Creates a padding.
  const Padding({required this.padding, this.child});

  /// The insets.
  final EdgeInsets padding;

  /// The child.
  final Widget? child;
}

/// Stub of Flutter's `EdgeInsets`.
class EdgeInsets {
  /// Insets on all sides.
  const EdgeInsets.all(this.value);

  /// The inset.
  final double value;
}

/// Stub of Flutter's `RadioListTile`.
class RadioListTile<T> extends Widget {
  /// Creates a radio list tile.
  const RadioListTile({
    required this.value,
    required this.groupValue,
    required this.onChanged,
    this.title,
  });

  /// This radio's value.
  final T value;

  /// The selected value of the group.
  final T? groupValue;

  /// Selection callback.
  final void Function(T?) onChanged;

  /// Title widget.
  final Widget? title;
}

/// Stub of Flutter's `MaterialPageRoute`.
class MaterialPageRoute<T> {
  /// Creates a route.
  MaterialPageRoute({required this.builder});

  /// Builds the page.
  final Widget Function(BuildContext) builder;
}

/// Stub of Flutter's `NavigatorState`.
class NavigatorState {
  /// Pushes [route].
  Future<T?> push<T>(MaterialPageRoute<T> route) async => null;

  /// Pops the top route.
  void pop() {}
}

/// Stub of Flutter's `Navigator`.
abstract final class Navigator {
  /// The navigator of [context].
  static NavigatorState of(BuildContext context) => NavigatorState();
}

/// Stub of Flutter's `TickerProvider`.
mixin TickerProvider {}

/// Stub of Flutter's `AnimationController`.
class AnimationController extends ChangeNotifier {
  /// Creates a controller.
  AnimationController({required this.vsync, this.duration});

  /// The ticker provider.
  final TickerProvider vsync;

  /// The animation duration.
  final Duration? duration;

  /// Starts the animation.
  void forward() {}
}

/// Stub of Flutter's `ScrollController`.
class ScrollController extends ChangeNotifier {
  /// Creates a controller.
  ScrollController({this.initialScrollOffset = 0});

  /// The initial offset.
  final double initialScrollOffset;
}
