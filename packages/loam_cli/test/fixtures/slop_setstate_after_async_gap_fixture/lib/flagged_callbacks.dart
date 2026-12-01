import 'dart:async';

import 'package:flutter/framework.dart';

class Ticker extends StatefulWidget {
  const Ticker();

  @override
  State<Ticker> createState() => _TickerState();
}

class _TickerState extends State<Ticker> {
  int value = 0;

  void delayed() {
    Future.delayed(const Duration(seconds: 1), () {
      setState(() => value = 1);
    });
  }

  void delayedAfterAnOuterGuard() {
    if (!mounted) return;
    Future<void>.delayed(
      const Duration(seconds: 1),
      () => setState(() => value = 2),
    );
  }

  void discardedTimer() {
    Timer(const Duration(seconds: 1), () => setState(() => value = 3));
  }

  void discardedPeriodicTimer() {
    Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => value++);
    });
  }

  void discardedSubscription(Stream<int> values) {
    values.listen((v) => setState(() => value = v));
  }

  void discardedSubscriptionOnDone(Stream<int> values) {
    values.listen(null, onDone: () => setState(() => value = 0));
  }

  void postFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setState(() => value = 4);
    });
  }
}
