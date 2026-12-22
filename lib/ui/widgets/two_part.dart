import 'package:flutter/material.dart';

import '../theme.dart';

/// Something to look at above the controls that go with it, or beside them
/// when the screen is low and wide. Scrolls if it still does not fit.
class TwoPart extends StatelessWidget {
  const TwoPart({
    super.key,
    required this.first,
    required this.second,
    this.fills = false,
    this.padding = const EdgeInsets.fromLTRB(kGutter, 24, kGutter, 4),
  });

  /// Gets whatever room [second] leaves.
  final Widget first;
  final Widget second;

  /// [first] stretches to any size, like a picture, instead of having one.
  final bool fills;
  final EdgeInsets padding;

  static const double _smallestPicture = 150;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth > box.maxHeight * 1.2) {
        return Padding(
          padding: padding.copyWith(top: 8),
          child: Row(
            children: [
              Expanded(
                child: fills ? first : SingleChildScrollView(child: first),
              ),
              const SizedBox(width: kGutter),
              Expanded(
                child: Center(child: SingleChildScrollView(child: second)),
              ),
            ],
          ),
        );
      }
      return ReadingColumn(
        child: CustomScrollView(
          physics: const ClampingScrollPhysics(),
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: fills
                          ? Stack(
                              children: [
                                const SizedBox(height: _smallestPicture),
                                Positioned.fill(child: first),
                              ],
                            )
                          : first,
                    ),
                    second,
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Keeps a column of content readable on wide screens.
class ReadingColumn extends StatelessWidget {
  const ReadingColumn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kColumn),
      child: child,
    ),
  );
}
