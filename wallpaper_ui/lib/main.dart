import 'package:flutter/material.dart';
import 'wallpaper_controller.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:window_manager/window_manager.dart';
import 'tray_controller.dart'; // NEW IMPORT


void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  WindowOptions windowOptions = const WindowOptions(
    size: Size(800, 600),
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.normal,
  );

  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
    
    // NEW: Tell Windows we will manually handle the Close button
    await windowManager.setPreventClose(true); 
  });

  // NEW: Boot up the System Tray Icon
  await AppTrayController().initSystemTray();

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

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with WindowListener {
  List<File> _videoFiles = [];
  String _galleryPath = '';

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this); // Listen for window events
    _scanForWallpapers();
  }
  @override
  void dispose() {
    windowManager.removeListener(this); // Clean up
    super.dispose();
  }
  // --- THE STEALTH MODE INTERCEPTOR ---
  // --- THE STEALTH MODE INTERCEPTOR & MEMORY FLUSH ---
  @override
  void onWindowClose() async {
    bool isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      // 1. Hide the UI window
      await windowManager.hide();
      
      // 2. RUTHLESS MEMORY FLUSH
      // This forces Flutter to delete all cached images, thumbnails, and UI canvases from RAM.
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      
      print("System Tray: UI Hidden and Memory Cache flushed.");
    }
  }

  // --- THE AUTO-SCANNER ---
  Future<void> _scanForWallpapers() async {
    final envPath = Platform.environment['USERPROFILE'];
    if (envPath == null) return;

    // 1. Define the dedicated folder
    final dir = Directory('$envPath\\Documents\\LiveWallpapers');

    // 2. If the folder doesn't exist yet, create it automatically!
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    setState(() {
      _galleryPath = dir.path;
    });

    // 3. Scan the folder for anything ending in .mp4
    final List<FileSystemEntity> entities = await dir.list().toList();
    final List<File> mp4s = [];

    for (var entity in entities) {
      if (entity is File && entity.path.toLowerCase().endsWith('.mp4')) {
        mp4s.add(entity);
      }
    }

    // 4. Update the UI with the found videos
    setState(() {
      _videoFiles = mp4s;
    });
  }
  // --- THE IMPORT PIPELINE ---
  Future<void> _importNewWallpaper() async {
    // 1. Open the native Windows file picker (only allow MP4s)
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp4'],
    );

    if (result != null && result.files.single.path != null) {
      // 2. Get the file the user selected
      File sourceFile = File(result.files.single.path!);
      String fileName = result.files.single.name;

      // 3. Define the destination in our LiveWallpapers folder
      String destinationPath = '$_galleryPath\\$fileName';

      // 4. Copy the file!
      try {
        await sourceFile.copy(destinationPath);
        print('Successfully imported: $fileName');
        
        // 5. Instantly refresh the UI to show the new video
        _scanForWallpapers();
      } catch (e) {
        print('Error copying file: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        
        title: const Text('Live Wallpaper Engine'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Rescan Folder',
            onPressed: _scanForWallpapers, // Manually trigger a rescan
          )
        ],
      ),
      body: Column(
        
        children: [
          // --- THE TOP CONTROL BAR ---
          Container(
            padding: const EdgeInsets.all(20),
            color: Colors.black26,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: () => WallpaperController.sendCommand('PLAY'),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Resume'),
                ),
                ElevatedButton.icon(
                  onPressed: () => WallpaperController.sendCommand('PAUSE'),
                  icon: const Icon(Icons.pause),
                  label: const Text('Pause'),
                ),
              ],
            ),
          ),
          
          // --- THE DYNAMIC GALLERY ---
          Expanded(
            child: _videoFiles.isEmpty
                ? _buildEmptyState()
                : _buildGalleryGrid(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importNewWallpaper,
        icon: const Icon(Icons.add),
        label: const Text('Add Wallpaper'),
        backgroundColor: Colors.blueAccent,
      ),
    );
  }

  // UI: What to show when the folder is empty
  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.folder_open, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          const Text(
            'No wallpapers found.',
            style: TextStyle(fontSize: 20, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          Text(
            'Drop .mp4 files into:\n$_galleryPath',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }

  // UI: The Grid of Videos
  Widget _buildGalleryGrid() {
    return GridView.builder(
      padding: const EdgeInsets.all(20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3, // 3 columns
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 16 / 9, // Widescreen aspect ratio for cards
      ),
      itemCount: _videoFiles.length,
      itemBuilder: (context, index) {
        final file = _videoFiles[index];
        // Extract just the file name (e.g., "yuta.mp4")
        final fileName = file.uri.pathSegments.last;

        return Card(
          clipBehavior: Clip.antiAlias,
          elevation: 4,
          child: InkWell(
            onTap: () {
              // FIRE THE BRIDGE COMMAND!
              WallpaperController.saveWallpaperChoice(file.path);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Placeholder gradient (later we can add real video thumbnails)
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.blueGrey, Colors.black87],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: const Icon(Icons.movie, size: 48, color: Colors.white24),
                ),
                // File Name Label
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    color: Colors.black54,
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      fileName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
