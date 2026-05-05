import 'dart:io';

class WallpaperController {
  static Future<void> sendCommand(String command) async {
    try {
      // 1. We construct the exact Native .NET script that we proved works!
      // Notice the \$ tells Dart to leave the $ character alone so PowerShell can read it.
      final script = '''
      \$pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', 'WallpaperEnginePipe', 'Out');
      \$pipe.Connect(2000);
      \$writer = New-Object System.IO.StreamWriter(\$pipe);
      \$writer.Write('$command');
      \$writer.Dispose();
      ''';

      // 2. We spawn a completely hidden, silent process to execute the pipeline
      final result = await Process.run('powershell', [
        '-NoProfile', 
        '-NonInteractive', 
        '-WindowStyle', 'Hidden', 
        '-Command', script
      ]);
      
      if (result.stderr.toString().isNotEmpty) {
        print('Pipeline Error: ${result.stderr}');
      } else {
        print('Success: Command "$command" hit the C++ Engine.');
      }
      
    } catch (e) {
      print('Critical Exception: $e');
    }
  }
}