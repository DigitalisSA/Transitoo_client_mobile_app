// lib/core/utils/frame_safe_mixin.dart
//
// BUILD-PHASE SAFETY NET
// ──────────────────────
// Flutter forbids UI side effects while a frame is being built:
//   • ScaffoldMessenger.showSnackBar() → "cannot be called during build"
//   • setState() on another widget     → "markNeedsBuild called during build"
//   • Navigator / DraggableScrollableController.animateTo()
//
// Those calls are legal from tap handlers, timers and awaited callbacks,
// but NOT from build(), didUpdateWidget(), initState() or layout callbacks.
//
// This mixin detects the scheduler phase and, when a frame is in flight,
// replays the side effect right AFTER that frame (addPostFrameCallback).
// Outside the build phase everything runs immediately — zero behaviour change.
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

mixin FrameSafeMixin<T extends StatefulWidget> on State<T> {
  /// True while Flutter is building / laying out / painting a frame.
  /// `didUpdateWidget` and `build` both run in `persistentCallbacks`.
  bool get isBuildPhase {
    final phase = SchedulerBinding.instance.schedulerPhase;
    return phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks;
  }

  /// Runs [action] immediately when safe, otherwise just after this frame.
  void frameSafe(VoidCallback action) {
    if (!mounted) return;
    if (!isBuildPhase) {
      action();
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      action();
    });
  }

  /// setState() that is legal from ANY context.
  /// During build the mutation is applied now and the rebuild is scheduled
  /// for the next frame (no "setState during build" assertion).
  void safeSetState(VoidCallback fn) {
    if (!mounted) return;
    if (!isBuildPhase) {
      setState(fn);
      return;
    }
    fn();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// SnackBar that can never explode during build.
  void safeSnackBar(SnackBar snackBar, {bool replaceCurrent = false}) {
    frameSafe(() {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      if (replaceCurrent) messenger.hideCurrentSnackBar();
      messenger.showSnackBar(snackBar);
    });
  }
}