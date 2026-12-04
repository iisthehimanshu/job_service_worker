import 'package:flutter/material.dart';

import 'worker_style.dart';

/// A track the worker drags a knob across to confirm, so a tap in a pocket
/// can't trigger it. With a screen reader it is a plain button.
class SlideToConfirm extends StatefulWidget {
  const SlideToConfirm({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.busy = false,
  });

  final String label;

  /// Called once the knob reaches the end. The knob stays there while
  /// [busy]; it springs back when [busy] turns false again.
  final Future<void> Function() onConfirmed;
  final bool busy;

  @override
  State<SlideToConfirm> createState() => _SlideToConfirmState();
}

class _SlideToConfirmState extends State<SlideToConfirm> {
  static const _height = 64.0;
  static const _knob = 52.0;
  static const _inset = 6.0;

  double _drag = 0;
  bool _confirming = false;

  @override
  void didUpdateWidget(SlideToConfirm old) {
    super.didUpdateWidget(old);
    if (old.busy && !widget.busy) setState(() => _drag = 0);
  }

  Future<void> _confirm() async {
    if (_confirming || widget.busy) return;
    _confirming = true;
    try {
      await widget.onConfirmed();
    } finally {
      _confirming = false;
      if (mounted && !widget.busy) setState(() => _drag = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      onTap: _confirm,
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, constraints) {
        final max = constraints.maxWidth - _knob - _inset * 2;
        final offset = widget.busy ? max : _drag.clamp(0.0, max);
        return Container(
          height: _height,
          decoration: BoxDecoration(color: WorkerColors.amberTint, borderRadius: BorderRadius.circular(_height / 2)),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: (1 - offset / (max <= 0 ? 1 : max)).clamp(0.0, 1.0),
                child: Text(
                  widget.label,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: WorkerColors.ink),
                ),
              ),
              Positioned(
                left: _inset + offset,
                top: _inset,
                child: GestureDetector(
                  onHorizontalDragUpdate: widget.busy
                      ? null
                      : (d) => setState(() => _drag = (_drag + d.delta.dx).clamp(0.0, max)),
                  onHorizontalDragEnd: widget.busy
                      ? null
                      : (_) {
                          if (_drag >= max * 0.9) {
                            setState(() => _drag = max);
                            _confirm();
                          } else {
                            setState(() => _drag = 0);
                          }
                        },
                  child: Container(
                    width: _knob,
                    height: _knob,
                    decoration: const BoxDecoration(color: WorkerColors.amber, shape: BoxShape.circle),
                    child: widget.busy
                        ? const Padding(
                            padding: EdgeInsets.all(15),
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: WorkerColors.ink),
                          )
                        : const Icon(Icons.arrow_forward_rounded, color: WorkerColors.ink),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}
