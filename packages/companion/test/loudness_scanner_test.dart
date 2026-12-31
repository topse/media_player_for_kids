import 'package:flutter_test/flutter_test.dart';

import 'package:media_player_for_kids_companion/loudness_scanner.dart';

/// ffmpeg's description of a file, which repeats its name and tags.
String _probe(String stream) =>
    "Input #0, wav, from 'C:\\music\\mono, 1 channel.wav':\n"
    '  Metadata:\n'
    '    title           : 44100 Hz, mono\n'
    '  Duration: 00:00:01.00, bitrate: 1411 kb/s\n'
    '  $stream\n'
    'At least one output file must be specified\n';

void main() {
  test('only the audio stream line decides', () {
    expect(
      isMonoAudio(
        _probe(
          'Stream #0:0: Audio: pcm_s16le ([1][0][0][0] / 0x0001), 44100 Hz, '
          'stereo, s16, 1411 kb/s',
        ),
      ),
      isFalse,
    );
    for (final stream in [
      'Stream #0:0: Audio: pcm_s16le, 44100 Hz, mono, s16, 705 kb/s',
      'Stream #0:0(und): Audio: flac, 48000 Hz, 1 channels (FL), s16',
      'Stream #0:1[0x2](eng): Audio: aac (LC), 44100 Hz, mono, fltp\r',
    ]) {
      expect(isMonoAudio(_probe(stream)), isTrue, reason: stream);
    }
  });

  test('no audio stream is not mono', () {
    expect(isMonoAudio(_probe('Stream #0:0: Video: mjpeg, mono')), isFalse);
    expect(isMonoAudio(''), isFalse);
  });
}
