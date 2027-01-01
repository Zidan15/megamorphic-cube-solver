import 'package:flutter/material.dart';

/// The buttons under a puzzle that plays turns: to the start, back, play,
/// forward and the speed.
class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.name,
    required this.startLabel,
    required this.playing,
    required this.speed,
    required this.onStart,
    required this.onPrevious,
    required this.onPlay,
    required this.onNext,
    required this.onSpeed,
  });

  /// Begins the keys of the buttons: 'solve' gives 'solve-play'.
  final String name;

  /// Words on the button that goes to the start.
  final String startLabel;

  /// Something moves by itself, so the button in the middle says Pause.
  final bool playing;
  final String speed;
  final VoidCallback? onStart, onPrevious, onPlay, onNext;
  final VoidCallback onSpeed;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          SizedBox(
            width: 60,
            child: TextButton(
              key: ValueKey('$name-reset'),
              style: _small,
              onPressed: onStart,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.first_page, size: 22),
                    Text(startLabel, style: const TextStyle(fontSize: 11)),
                  ],
                ),
              ),
            ),
          ),
          IconButton.filledTonal(
            key: ValueKey('$name-prev'),
            tooltip: 'Previous',
            iconSize: 28,
            icon: const Icon(Icons.skip_previous),
            onPressed: onPrevious,
          ),
          IconButton.filled(
            key: ValueKey('$name-play'),
            tooltip: playing ? 'Pause' : 'Play',
            iconSize: 36,
            icon: Icon(playing ? Icons.pause : Icons.play_arrow),
            onPressed: onPlay,
          ),
          IconButton.filledTonal(
            key: ValueKey('$name-next'),
            tooltip: 'Next',
            iconSize: 28,
            icon: const Icon(Icons.skip_next),
            onPressed: onNext,
          ),
          SizedBox(
            width: 72,
            child: TextButton(
              key: ValueKey('$name-speed'),
              style: _small,
              onPressed: onSpeed,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ExcludeSemantics(
                      child: Text('Speed', style: TextStyle(fontSize: 11)),
                    ),
                    Text(speed, semanticsLabel: 'Speed: $speed'),
                  ],
                ),
              ),
            ),
          ),
        ],
      );

  static final ButtonStyle _small = TextButton.styleFrom(
    minimumSize: const Size(52, 48),
    padding: const EdgeInsets.symmetric(horizontal: 4),
  );
}
