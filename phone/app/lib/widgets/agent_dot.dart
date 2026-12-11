// 8 px agent color dot and glowing signal-lamp orb.
import 'package:flutter/material.dart';

import '../app/theme.dart';

/// 8 px circular dot colored by agent id.
class AgentDot extends StatelessWidget {
  const AgentDot({super.key, required this.agent, this.size = 8});

  final String agent;
  final double size;

  @override
  Widget build(BuildContext context) {
    return StatusDot(color: agentColor(agent), size: size);
  }
}

/// Circular indicator dot, optionally with a signal-lamp glow.
class StatusDot extends StatelessWidget {
  const StatusDot({
    super.key,
    required this.color,
    this.size = 8,
    this.glow = false,
  });

  final Color color;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: glow
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.65),
                  blurRadius: size * 0.85,
                  spreadRadius: size * 0.12,
                ),
              ]
            : null,
      ),
    );
  }
}
