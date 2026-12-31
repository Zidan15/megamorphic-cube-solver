import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets a mouse move a sideways list: by dragging it, or with a normal wheel.
class SideScroll extends StatelessWidget {
  const SideScroll({super.key, required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !controller.hasClients) return;
    // A sideways wheel or trackpad already works.
    if (e.scrollDelta.dx != 0 || e.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final pos = controller.position;
      controller.jumpTo((pos.pixels + e.scrollDelta.dy)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: _onSignal,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context)
              .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: child,
        ),
      );
}
