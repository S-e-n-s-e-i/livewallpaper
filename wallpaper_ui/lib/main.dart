import 'package:flutter/material.dart';
import 'wallpaper_controller.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:window_manager/window_manager.dart';
import 'tray_controller.dart'; // NEW IMPORT
import 'dart:async'; // NEW IMPORT FOR THE RADAR LOOP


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

  // --- THE SHAPE-SHIFTER STATE ---
  bool _isDockMode = false;
  List<AppWindow> _openApps = [];
  Timer? _radarTimer; // NEW: The Live Radar Loop
  int? _hoveredIndex; // Tracks the macOS hover effect

  void _startRadarLoop() async {
    final apps = await WallpaperController.getOpenApps();
    if (mounted) setState(() => _openApps = apps);

    _radarTimer = Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
      final updatedApps = await WallpaperController.getOpenApps();
      
      if (mounted) {
        // --- THE UI OPTIMIZATION (DIFF CHECK) ---
        bool uiNeedsRedraw = false;
        
        // 1. Did the total number of apps change?
        if (_openApps.length != updatedApps.length) {
          uiNeedsRedraw = true;
        } else {
          // 2. Are the apps exactly the same, in the exact same order?
          for (int i = 0; i < _openApps.length; i++) {
            if (_openApps[i].id != updatedApps[i].id) {
              uiNeedsRedraw = true;
              break;
            }
          }
        }

        // 3. ONLY trigger the GPU if the layout actually changed!
        if (uiNeedsRedraw) {
          setState(() => _openApps = updatedApps);
        }
      }
    });
  }
  void _stopRadarLoop() {
    _radarTimer?.cancel();
    _radarTimer = null;
    setState(() => _openApps = []); // Clear the UI
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _scanForWallpapers();
  }

  @override
  void dispose() {
    _radarTimer?.cancel(); // Kill the timer on exit
    _stopRadarLoop(); // Ensure the radar loop is stopped
    windowManager.removeListener(this);
    super.dispose();
  }

  void _toggleMorph() async {
    setState(() {
      _isDockMode = !_isDockMode;
    });

    if (_isDockMode) {
      await WallpaperController.sendCommand('DOCK|ENABLE');
      await WallpaperController.sendCommand('MORPH|TASKBAR');
      
      // FIRE UP THE LIVE FEED!
      _startRadarLoop();

    } else {
      await WallpaperController.sendCommand('MORPH|GALLERY');
      await WallpaperController.sendCommand('DOCK|DISABLE');
      
      // KILL THE LIVE FEED!
      _stopRadarLoop();
    }
  }
  // --- THE STEALTH MODE INTERCEPTOR ---
  @override
  void onWindowClose() async {
    bool isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      await windowManager.hide();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      print("System Tray: UI Hidden and Memory Cache flushed.");
    }
  }

  Future<void> _scanForWallpapers() async {
    final envPath = Platform.environment['USERPROFILE'];
    if (envPath == null) return;
    final dir = Directory('$envPath\\Documents\\LiveWallpapers');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    setState(() {
      _galleryPath = dir.path;
    });
    final List<FileSystemEntity> entities = await dir.list().toList();
    final List<File> mp4s = [];
    for (var entity in entities) {
      if (entity is File && entity.path.toLowerCase().endsWith('.mp4')) {
        mp4s.add(entity);
      }
    }
    setState(() {
      _videoFiles = mp4s;
    });
  }

  Future<void> _importNewWallpaper() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp4'],
    );
    if (result != null && result.files.single.path != null) {
      File sourceFile = File(result.files.single.path!);
      String fileName = result.files.single.name;
      String destinationPath = '$_galleryPath\\$fileName';
      try {
        await sourceFile.copy(destinationPath);
        _scanForWallpapers();
      } catch (e) {
        print('Error copying file: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // CRITICAL: The Scaffold MUST be transparent for C++ glass to work!
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: _isDockMode ? _buildDockUI() : _buildGalleryUI(),
    );
  }

  // --- UI STATE A: THE DOCK (WITH RADAR) ---
  Widget _buildDockUI() {
    return Center(
      child: Container(
        height: 80,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.20),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // --- NEW: START MENU BUTTON ---
            IconButton(
              icon: const Icon(Icons.window, color: Colors.blueAccent, size: 30),
              tooltip: 'Start Menu',
              onPressed: () => WallpaperController.sendCommand('SYS|START_MENU'),
            ),
            const VerticalDivider(
              color: Colors.white24,
              indent: 20,
              endIndent: 20,
            ),

            /*// MEDIA CONTROLS
            IconButton(
              icon: const Icon(Icons.play_arrow, color: Colors.white, size: 30),
              onPressed: () => WallpaperController.sendCommand('PLAY'),
            ),
            IconButton(
              icon: const Icon(Icons.pause, color: Colors.white, size: 30),
              onPressed: () => WallpaperController.sendCommand('PAUSE'),
            ),*/
            const VerticalDivider(
              color: Colors.white24,
              indent: 20,
              endIndent: 20,
            ),

            // APP RADAR
            if (_openApps.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white54,
                  ),
                ),
              )
            else
              ..._openApps.asMap().entries.map((entry) {
                int index = entry.key;
                var app = entry.value;

                // --- PHASE 5: THE macOS HOVER MATH ---
                bool isHovered = _hoveredIndex == index;
                bool isAdjacent = _hoveredIndex != null && (_hoveredIndex! - index).abs() == 1;

                // Subtle scaling to fit your 44x44 constraints cleanly
                double scale = isHovered ? 1.4 : (isAdjacent ? 1.15 : 1.0);
                double translateY = isHovered ? -10.0 : (isAdjacent ? -4.0 : 0.0);

                return MouseRegion(
                  onEnter: (_) => setState(() => _hoveredIndex = index),
                  onExit: (_) => setState(() => _hoveredIndex = null),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutBack,
                    transform: Matrix4.identity()
                      ..translate(0.0, translateY, 0.0)
                      ..scale(scale, scale, 1.0),
                    alignment: Alignment.center,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Tooltip(
                        message: app.cleanTitle,
                        preferBelow: false,
                        waitDuration: const Duration(milliseconds: 2500),
                        child: InkWell(
                          onTap: () {
                            WallpaperController.sendCommand('FOCUS|${app.id}');
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                alignment: Alignment.center,
                                child: app.iconPath.isNotEmpty
                                    ? Image.file(
                                        File(app.iconPath),
                                        width: 32,
                                        height: 32,
                                        key: ValueKey(app.iconPath),
                                        errorBuilder: (context, error, stackTrace) {
                                          return const Icon(
                                            Icons.window,
                                            color: Colors.white,
                                          );
                                        },
                                      )
                                    : const Icon(
                                        Icons.window,
                                        color: Colors.white,
                                      ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 3,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: Colors.blueAccent.withValues(alpha: 0.8),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),

            const VerticalDivider(
              color: Colors.white24,
              indent: 20,
              endIndent: 20,
            ),

            // --- NEW: SYSTEM TRAY BUTTON ---
            IconButton(
              icon: const Icon(Icons.wifi, color: Colors.white, size: 28),
              tooltip: 'Action Center',
              onPressed: () => WallpaperController.sendCommand('SYS|ACTION_CENTER'),
            ),

            // EXPAND BUTTON
            IconButton(
              icon: const Icon(Icons.open_in_full, color: Colors.blueAccent, size: 30),
              tooltip: 'Expand to Gallery',
              onPressed: _toggleMorph,
            ),
          ],
        ),
      ),
    );
  }
  // --- UI STATE B: THE GALLERY ---
  Widget _buildGalleryUI() {
    return Container(
      color: const Color(0xFF1E1E1E), // Solid dark background for gallery mode
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Live Wallpaper Engine'),
          centerTitle: true,
          backgroundColor: Colors.black87,
          leading: IconButton(
            icon: const Icon(Icons.minimize),
            tooltip: 'Morph to Taskbar',
            onPressed: _toggleMorph, // The Morph Trigger!
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Rescan Folder',
              onPressed: _scanForWallpapers,
            )
          ],
        ),
        body: Column(
          children: [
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
            Expanded(
              child: _videoFiles.isEmpty ? _buildEmptyState() : _buildGalleryGrid(),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _importNewWallpaper,
          icon: const Icon(Icons.add),
          label: const Text('Add Wallpaper'),
          backgroundColor: Colors.blueAccent,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.folder_open, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          const Text('No wallpapers found.', style: TextStyle(fontSize: 20, color: Colors.grey)),
          const SizedBox(height: 8),
          Text('Drop .mp4 files into:\n$_galleryPath', textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildGalleryGrid() {
    return GridView.builder(
      padding: const EdgeInsets.all(20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 16 / 9,
      ),
      itemCount: _videoFiles.length,
      itemBuilder: (context, index) {
        final file = _videoFiles[index];
        final fileName = file.uri.pathSegments.last;
        return Card(
          clipBehavior: Clip.antiAlias,
          elevation: 4,
          child: InkWell(
            onTap: () {
              WallpaperController.saveWallpaperChoice(file.path);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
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
                Positioned(
                  bottom: 0, left: 0, right: 0,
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