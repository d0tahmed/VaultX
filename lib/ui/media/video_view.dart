import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../crypto/crypto_errors.dart';
import '../../models/vault_document.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/index_mark.dart';
import 'media_screen.dart';

/// Plays an encrypted video. Pieces are decrypted as the player asks for them.
class VideoView extends StatefulWidget {
  const VideoView({
    super.key,
    required this.item,
    required this.active,
    required this.controls,
    required this.onTap,
  });

  final MediaItem item;

  /// False once swiped away.
  final bool active;
  final bool controls;
  final VoidCallback onTap;

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  late final VaultController _vault = context.read();
  VideoPlayerController? _player;
  String? _token;
  String? _error;
  Timer? _awake;

  @override
  void initState() {
    super.initState();
    if (widget.active) _open();
  }

  @override
  void didUpdateWidget(VideoView old) {
    super.didUpdateWidget(old);
    if (widget.active && _player == null) _open();
    if (!widget.active) _player?.pause();
  }

  @override
  void dispose() {
    _awake?.cancel();
    final token = _token;
    unawaited(
      _player?.dispose().whenComplete(() {
        if (token != null) _vault.closeVideo(token);
      }),
    );
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final shared = await _vault.openVideo(widget.item);
      if (!mounted) return await _vault.closeVideo(shared.token);
      _token = shared.token;
      final player = VideoPlayerController.contentUri(shared.uri);
      _player = player;
      await player.initialize();
      if (!mounted) return;
      setState(() {});
      await player.play();
      // Watching counts as use, or a long video would lock the vault.
      _awake = Timer.periodic(const Duration(seconds: 20), (_) {
        if (player.value.isPlaying) _vault.touched();
      });
    } on Exception catch (e) {
      if (mounted) {
        setState(
          () => _error = e is CryptoFailure
              ? explain(e)
              : 'This phone cannot play this video. You can still save a copy '
                    'of it.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final ready = player != null && player.value.isInitialized;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_error case final error?)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  error,
                  textAlign: TextAlign.center,
                  style: Face.body.copyWith(color: Colors.white),
                ),
              ),
            )
          else if (ready)
            Center(
              child: AspectRatio(
                aspectRatio: player.value.aspectRatio,
                child: VideoPlayer(player),
              ),
            )
          else if (widget.item.hasThumbnail)
            SealedThumbnail(item: widget.item, fit: BoxFit.contain),
          if (ready && widget.controls)
            Align(
              alignment: Alignment.bottomCenter,
              child: _Controls(player: player),
            ),
        ],
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.player});
  final VideoPlayerController player;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0x99000000),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, kGutter, 4),
        child: ValueListenableBuilder(
          valueListenable: player,
          builder: (context, value, _) {
            final ended = value.position >= value.duration && !value.isPlaying;
            return Row(
              children: [
                IconButton(
                  tooltip: value.isPlaying ? 'Pause' : 'Play',
                  iconSize: 34,
                  color: Colors.white,
                  icon: Icon(
                    value.isPlaying
                        ? Icons.pause_sharp
                        : ended
                        ? Icons.replay_sharp
                        : Icons.play_arrow_sharp,
                  ),
                  onPressed: () async {
                    if (value.isPlaying) return player.pause();
                    if (ended) await player.seekTo(Duration.zero);
                    await player.play();
                  },
                ),
                Expanded(
                  child: _Track(player: player, value: value),
                ),
                const SizedBox(width: 14),
                Text(
                  '${clock(value.position)} / ${clock(value.duration)}',
                  style: Face.numeral.copyWith(
                    color: Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _Track extends StatelessWidget {
  const _Track({required this.player, required this.value});
  final VideoPlayerController player;
  final VideoPlayerValue value;

  @override
  Widget build(BuildContext context) {
    final length = value.duration.inMilliseconds;
    final share = length == 0
        ? 0.0
        : (value.position.inMilliseconds / length).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, box) {
        void seek(double x) =>
            player.seekTo(value.duration * (x / box.maxWidth).clamp(0.0, 1.0));
        return Semantics(
          slider: true,
          label: 'Position',
          value: clock(value.position),
          onIncrease: () =>
              player.seekTo(value.position + const Duration(seconds: 10)),
          onDecrease: () =>
              player.seekTo(value.position - const Duration(seconds: 10)),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => seek(details.localPosition.dx),
            onHorizontalDragUpdate: (details) => seek(details.localPosition.dx),
            child: CustomPaint(
              size: Size(box.maxWidth, 48),
              painter: _TrackPainter(share, context.palette.index),
            ),
          ),
        );
      },
    );
  }
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter(this.share, this.index);
  final double share;
  final Color index;

  @override
  void paint(Canvas canvas, Size size) {
    const ticks = 40;
    final pen = Paint()..strokeWidth = 1.5;
    for (var i = 0; i <= ticks; i++) {
      final x = size.width * i / ticks;
      pen.color = Colors.white.withValues(alpha: i / ticks <= share ? 1 : 0.35);
      canvas.drawLine(Offset(x, 34), Offset(x, i % 10 == 0 ? 22 : 26), pen);
    }
    paintIndexMark(canvas, Offset(size.width * share, 21), index);
  }

  @override
  bool shouldRepaint(_TrackPainter old) => old.share != share;
}
