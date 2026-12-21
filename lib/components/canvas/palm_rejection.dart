import 'package:flutter/gestures.dart';

bool isStylusKind(PointerDeviceKind kind) =>
    kind == .stylus || kind == .invertedStylus;

/// Decides whether a touch is likely to be a palm (or a resting finger)
/// rather than an intentional touch, based on what the stylus is doing.
class PalmRejection {
  new({this.isEnabled = _alwaysEnabled});

  /// Lets the user turn palm rejection off in the settings.
  final bool Function() isEnabled;
  static bool _alwaysEnabled() => true;

  /// Touches are rejected for this long after the last stylus event,
  /// so that hovering (e.g. Apple Pencil on M2+ iPads) or briefly lifting
  /// the stylus between words still counts as the stylus being in use.
  static const stylusTimeout = Duration(milliseconds: 500);

  /// A touch that started this soon before the stylus touched down
  /// is treated as a palm, and whatever it did is reverted.
  static const palmLeadTime = Duration(milliseconds: 150);

  /// Touches with a larger contact radius (in logical pixels) are palms.
  /// On iOS this comes from `UITouch.majorRadius`.
  static const palmRadius = 35.0;

  final _stylusPointers = <int>{};
  Duration? _lastStylusEvent;
  var _stylusSeen = false;

  void handleEvent(PointerEvent event) {
    if (!isStylusKind(event.kind)) return;
    _stylusSeen = true;

    if (event is PointerDownEvent) {
      _stylusPointers.add(event.pointer);
    } else if (event is PointerUpEvent ||
        event is PointerCancelEvent ||
        event is PointerRemovedEvent) {
      _stylusPointers.remove(event.pointer);
    }
    _lastStylusEvent = event.timeStamp;
  }

  bool isStylusActive(Duration now) {
    if (_stylusPointers.isNotEmpty) return true;
    final lastStylusEvent = _lastStylusEvent;
    if (lastStylusEvent == null) return false;
    return now - lastStylusEvent <= stylusTimeout;
  }

  /// Only applied once a stylus has been used, so that finger-only users
  /// with large contact areas aren't affected.
  bool isLargeContact(PointerEvent event) =>
      isEnabled() && _stylusSeen && event.radiusMajor >= palmRadius;

  bool isPalm(PointerEvent event) =>
      isEnabled() &&
      event.kind == .touch &&
      (isStylusActive(event.timeStamp) || isLargeContact(event));
}

/// A [ScaleGestureRecognizer] that ignores palm touches while a stylus is
/// in use, so that they can't pan, zoom, or turn a stroke into a pinch.
///
/// Touches that were already being tracked when the stylus touches down
/// are cancelled. [onPalmRejected] is called just before each cancellation,
/// with `revert: true` if the touch is likely to have been a palm all along
/// and its effect should be undone.
class PalmRejectingScaleGestureRecognizer extends ScaleGestureRecognizer {
  new({super.debugOwner, required this.palmRejection, this.onPalmRejected});

  final PalmRejection palmRejection;
  void Function({required bool revert})? onPalmRejected;

  final _touches = <int, ({Duration down, PointerEvent last})>{};

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (palmRejection.isPalm(event)) return false;
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (isStylusKind(event.kind)) {
      palmRejection.handleEvent(event);
      if (palmRejection.isEnabled())
        for (final MapEntry(key: pointer, value: touch)
            in _touches.entries.toList()) {
          _rejectTouch(
            pointer,
            revert: event.timeStamp - touch.down <= PalmRejection.palmLeadTime,
          );
        }
    } else if (event.kind == .touch) {
      _touches[event.pointer] = (down: event.timeStamp, last: event);
    }
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    palmRejection.handleEvent(event);
    final touch = _touches[event.pointer];
    if (touch != null) {
      if (event is PointerUpEvent || event is PointerCancelEvent) {
        _touches.remove(event.pointer);
      } else if (event is PointerMoveEvent) {
        _touches[event.pointer] = (down: touch.down, last: event);
        if (palmRejection.isLargeContact(event)) {
          _rejectTouch(event.pointer, revert: true);
          return;
        }
      }
    }
    super.handleEvent(event);
  }

  void _rejectTouch(int pointer, {required bool revert}) {
    final last = _touches.remove(pointer)!.last;
    onPalmRejected?.call(revert: revert);
    // The superclass removes the pointer from its focal point and
    // pointer count, ends the current gesture, and stops tracking it.
    super.handleEvent(
      PointerCancelEvent(
        viewId: last.viewId,
        timeStamp: last.timeStamp,
        pointer: pointer,
        kind: last.kind,
        device: last.device,
        position: last.position,
      ).transformed(last.transform),
    );
    // Also stops the palm from moving images or tapping on text
    GestureBinding.instance.cancelPointer(pointer);
  }

  @override
  void dispose() {
    _touches.clear();
    super.dispose();
  }
}
