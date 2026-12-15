/// Silence-Cut ffmpeg adapter (v1.0.25): sirf ye file
/// `ffmpeg_kit_flutter_new` import karti hai — wahi API jo
/// clipping/video-export services pehle se use kar rahi hain
/// (executeWithArgumentsAsync + log/statistics callbacks).
library;
import 'dart:async';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

import 'silence_cut_service.dart';

class FfmpegKitRunner implements FfmpegRunner {
  @override
  Future<FfmpegRunResult> run(
    List<String> args, {
    void Function(String line)? onLogLine,
    void Function(double timeSeconds)? onTimeSeconds,
  }) async {
    final completer = Completer<FfmpegRunResult>();
    final logBuffer = StringBuffer();

    await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final returnCode = await session.getReturnCode();
        final code = ReturnCode.isSuccess(returnCode)
            ? 0
            : (returnCode?.getValue() ?? 1);
        if (!completer.isCompleted) {
          completer.complete(
            FfmpegRunResult(returnCode: code, log: logBuffer.toString()),
          );
        }
      },
      (log) {
        final message = log.getMessage();
        logBuffer.write(message);
        // ffmpeg log chunks may contain several lines; forward each line
        // so progress `time=` parsing in the service works.
        for (final line in message.split('\n')) {
          if (line.trim().isNotEmpty) onLogLine?.call(line);
        }
      },
      (statistics) {
        // getTime() is processed output time in milliseconds.
        onTimeSeconds?.call(statistics.getTime() / 1000.0);
      },
    );

    return completer.future;
  }
}
