import 'package:flutter/material.dart';

/// Presentation is chosen before the keyboard consumes any layout space.
abstract final class WorkspaceLayout {
  /// Uses iOS navigation transitions unless the user requests reduced motion.
  static PageRoute<T> route<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return PageRouteBuilder<T>(
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      );
    }
    return MaterialPageRoute<T>(builder: builder);
  }

  static bool isCompact(Size size) => size.width < 744 || size.height < 600;

  static bool compactOf(BuildContext context) =>
      isCompact(MediaQuery.sizeOf(context));
}
