import 'dart:io';
import 'dart:convert';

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
  static Future<void> saveWallpaperChoice(String videoPath) async {
    try {
      // 1. Get the current user's Documents folder dynamically
      final envPath = Platform.environment['USERPROFILE'];
      if (envPath == null) return;
      
      final configPath = '$envPath\\Documents\\engine_config.txt';
      final file = File(configPath);
      
      // 2. Write the raw file path to the text document
      await file.writeAsString(videoPath);
      print('Saved persistence file: $configPath');
      
      // 3. Send the command to the live engine via our existing pipeline
      await sendCommand('CHANGE|file:///$videoPath');
      
    } catch (e) {
      print('Failed to save config: $e');
    }
  }
  
  static Future<List<AppWindow>> getOpenApps() async {
    try {
      // 1. Tell C++ to scan the OS and write the file
      await sendCommand('GET_APPS');

      // 2. Give C++ a tiny 50ms window to finish writing to the SSD
      await Future.delayed(const Duration(milliseconds: 50));

      // 3. Find the file
      Map<String, String> envVars = Platform.environment;
      String? userProfile = envVars['USERPROFILE'];
      if (userProfile == null) return [];

      String radarPath = '$userProfile\\Documents\\radar_apps.json';
      File radarFile = File(radarPath);

      // 4. If the file exists, read it and parse the JSON!
      if (await radarFile.exists()) {
        String jsonString = await radarFile.readAsString();
        List<dynamic> jsonList = jsonDecode(jsonString);
        return jsonList.map((json) => AppWindow.fromJson(json)).toList();
      }
    } catch (e) {
      print('Radar Error: $e');
    }
    return [];
  }
}
class AppWindow {
  final int id;
  final String title;
  final String cleanTitle; // NEW: The pretty name!
  final String iconPath; 

  AppWindow({required this.id, required this.title, required this.cleanTitle, required this.iconPath});

  factory AppWindow.fromJson(Map<String, dynamic> json) {
    String rawTitle = json['title'];
    String prettyTitle = rawTitle;

    // Split the string by " - " and grab the very last part (usually the App Name)
    if (rawTitle.contains(' - ')) {
      prettyTitle = rawTitle.split(' - ').last.trim();
    } else if (rawTitle.contains(' | ')) {
      prettyTitle = rawTitle.split(' | ').last.trim();
    }

    return AppWindow(
      id: json['id'],
      title: rawTitle,
      cleanTitle: prettyTitle, // Save the cleaned up version
      iconPath: json['iconPath'] ?? '',
    );
  }
}