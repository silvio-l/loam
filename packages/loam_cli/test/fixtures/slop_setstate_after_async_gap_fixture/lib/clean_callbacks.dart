import 'dart:async';

import 'package:flutter/framework.dart';

class Clock extends StatefulWidget {
  const Clock();

  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> {
  int value = 0;
  Timer? _timer;
  StreamSubscription<int>? _subscription;
  final List<StreamSubscription<int>> _subscriptions = [];

  @override
  void dispose() {
    _timer?.cancel();
    _subscription?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  void guardedDelayed() {
    Future.delayed(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() => value = 1);
    });
  }

  void wrappedDelayed() {
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted) setState(() => value = 2);
    });
  }

  void keptTimer() {
    _timer = Timer(const Duration(seconds: 1), () => setState(() => value = 3));
  }

  void keptPeriodicTimer() {
    _timer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() => value++),
    );
  }

  void guardedDiscardedTimer() {
    Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => value = 4);
    });
  }

  void keptSubscription(Stream<int> values) {
    _subscription = values.listen((v) => setState(() => value = v));
  }

  void subscriptionInAList(Stream<int> values) {
    _subscriptions.add(values.listen((v) => setState(() => value = v)));
  }

  void guardedPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => value = 5);
    });
  }

  void nestedClosureInPostFrame(List<int> values) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final v in values) {
        [v].forEach((x) => setState(() => value = x));
      }
    });
  }

  void tearOff() {
    WidgetsBinding.instance.addPostFrameCallback(_onFrame);
  }

  void _onFrame(Duration _) => setState(() => value = 6);

  void syncCallback(List<int> values) {
    values.forEach((v) => setState(() => value = v));
  }
}
