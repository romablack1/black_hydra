import 'package:flutter/material.dart';

class HydraBrand extends StatelessWidget {
  const HydraBrand({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.asset(
            'assets/brand/black_hydra_logo.png',
            width: compact ? 62 : 104,
            height: compact ? 40 : 68,
            fit: BoxFit.contain,
          ),
        ),
        SizedBox(width: compact ? 8 : 12),
        Flexible(
          fit: FlexFit.loose,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'BLACK HYDRA',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 15 : 22,
                  fontWeight: FontWeight.w900,
                  letterSpacing: compact ? 0.8 : 1.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'PRIVATE REMOTE ACCESS',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .56),
                  fontSize: compact ? 7 : 9,
                  letterSpacing: compact ? 1.0 : 2,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
