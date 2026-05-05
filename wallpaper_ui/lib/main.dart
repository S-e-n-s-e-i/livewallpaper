import 'package:flutter/material.dart';
import 'wallpaper_controller.dart';

void main() {
  runApp(const WallpaperApp());
}

class WallpaperApp extends StatelessWidget {
  const WallpaperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const DashboardScreen(),
    );
  }
}

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Wallpaper Engine'),
        centerTitle: true,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Engine Controls',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 30),
            
            // PLAY BUTTON
            ElevatedButton.icon(
              onPressed: () => WallpaperController.sendCommand('PLAY'),
              icon: const Icon(Icons.play_arrow),
              label: const Padding(
                padding: EdgeInsets.all(12.0),
                child: Text('Resume Engine', style: TextStyle(fontSize: 18)),
              ),
            ),
            const SizedBox(height: 20),

            // PAUSE BUTTON
            ElevatedButton.icon(
              onPressed: () => WallpaperController.sendCommand('PAUSE'),
              icon: const Icon(Icons.pause),
              label: const Padding(
                padding: EdgeInsets.all(12.0),
                child: Text('Pause Engine', style: TextStyle(fontSize: 18)),
              ),
            ),
            const SizedBox(height: 40),

            // CHANGE WALLPAPER TEST BUTTON
            OutlinedButton.icon(
              onPressed: () {
                // WARNING: Make sure this is a real video path!
                String testVideoPath = r'C:\Users\maala\Downloads\wallpapers\hulk.mp4';
                
                // MAKE SURE IT CALLS THIS:
                WallpaperController.saveWallpaperChoice(testVideoPath);
              },
              icon: const Icon(Icons.swap_calls),
              label: const Text('Test Video Swap'),
            ),
            
          ],
        ),
      ),
    );
  }
}