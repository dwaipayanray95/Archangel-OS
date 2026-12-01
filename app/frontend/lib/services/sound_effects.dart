import 'dart:async';
import 'dart:io' show Platform;

import 'package:audioplayers/audioplayers.dart';

/// Minimal, non-intrusive system UI sound cues.
enum AxSound {
  unlock('sounds/sfx_unlock.wav', 0.35),
  lock('sounds/sfx_lock.wav', 0.32),
  windowOpen('sounds/sfx_window_open.wav', 0.28),
  windowClose('sounds/sfx_window_close.wav', 0.26),
  connected('sounds/sfx_connected.wav', 0.34),
  palette('sounds/sfx_palette.wav', 0.22);

  const AxSound(this.asset, this.volume);
  final String asset;
  final double volume;
}

/// Plays subtle OS sound effects when [enabled] is true.
///
/// Silent under `flutter test` unless [testObserver] is set.
class SoundEffects {
  SoundEffects._();

  static bool enabled = !Platform.environment.containsKey('FLUTTER_TEST') && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  /// Optional test hook invoked instead of audioplayers when non-null.
  static void Function(AxSound sound)? testObserver;

  static final Map<AxSound, DateTime> _lastPlayed = {};
  static const _cooldown = Duration(milliseconds: 45);
  static final List<AudioPlayer> _pool = [];
  static const _maxPool = 4;

  static void play(AxSound sound) {
    if (!enabled) return;
    final now = DateTime.now();
    final prev = _lastPlayed[sound];
    if (prev != null && now.difference(prev) < _cooldown) return;
    _lastPlayed[sound] = now;

    final observer = testObserver;
    if (observer != null) {
      observer(sound);
      return;
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;

    unawaited(_playAsync(sound));
  }

  static Future<void> _playAsync(AxSound sound) async {
    try {
      final player = AudioPlayer();
      _pool.add(player);
      if (_pool.length > _maxPool) {
        final old = _pool.removeAt(0);
        unawaited(old.dispose().catchError((_) {}));
      }
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setVolume(sound.volume);
      await player.play(AssetSource(sound.asset));
    } catch (_) {
      // Audio is purely cosmetic; never disrupt the UI.
    }
  }
}
