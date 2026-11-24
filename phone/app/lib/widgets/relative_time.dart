// Relative timestamp text that ticks every 30 seconds.
import 'dart:async';

import 'package:flutter/material.dart';

import '../app/theme.dart';

/// Formats [time] relative to [now], e.g. "4 min", "just now", or "9 min ago".
String formatRelativeTime(
  DateTime time, {
  DateTime? now,
  bool withAgo = false,
}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(time);
  if (diff.inSeconds < 60) {
    return 'just now';
  }
  final suffix = withAgo ? ' ago' : '';
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes} min$suffix';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours} hr$suffix';
  }
  return '${diff.inDays} d$suffix';
}

/// Formats a local wall-clock time as "9:12".
String formatClockTime(DateTime time) {
  final local = time.toLocal();
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour12:$minute';
}

/// Displays a relative timestamp and refreshes it every 30 seconds.
class RelativeTime extends StatefulWidget {
  const RelativeTime({
    super.key,
    required this.time,
    this.withAgo = false,
    this.prefix = '',
    this.style,
    this.clock,
  });

  final DateTime? time;
  final bool withAgo;
  final String prefix;
  final TextStyle? style;
  final DateTime Function()? clock;

  @override
  State<RelativeTime> createState() => _RelativeTimeState();
}

class _RelativeTimeState extends State<RelativeTime> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.time;
    if (target == null) {
      return const SizedBox.shrink();
    }
    final now = widget.clock?.call() ?? DateTime.now();
    final label = formatRelativeTime(target, now: now, withAgo: widget.withAgo);
    return Text(
      '${widget.prefix}$label',
      style: widget.style ?? AmbientType.meta(),
    );
  }
}
