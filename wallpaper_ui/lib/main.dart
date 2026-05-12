import 'package:flutter/material.dart';
import 'wallpaper_controller.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:window_manager/window_manager.dart';
import 'tray_controller.dart';
import 'dart:async';
import 'utility_controller.dart';

bool utility = false;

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

    await windowManager.setPreventClose(true);
  });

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

  bool _isDockMode = false;
  List<AppWindow> _openApps = [];
  Timer? _radarTimer;
  int? _hoveredIndex;

  bool _hideForFullscreen = false;
  bool _isMinimized = false;

  void _startRadarLoop() async {
    final radarData = await WallpaperController.getRadarData();

    if (mounted) {
      setState(() {
        _hideForFullscreen = radarData['isFullscreen'];
        _openApps = radarData['apps'];
      });
    }

    _radarTimer = Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
      final updatedData = await WallpaperController.getRadarData();
      final bool updatedFullscreen = updatedData['isFullscreen'];
      final List<AppWindow> updatedApps = updatedData['apps'];

      if (mounted) {
        bool uiNeedsRedraw = false;

        if (_hideForFullscreen != updatedFullscreen) {
          uiNeedsRedraw = true;
        }

        if (!uiNeedsRedraw && _openApps.length != updatedApps.length) {
          uiNeedsRedraw = true;
        } else if (!uiNeedsRedraw) {
          for (int i = 0; i < _openApps.length; i++) {
            if (_openApps[i].id != updatedApps[i].id) {
              uiNeedsRedraw = true;
              break;
            }
          }
        }

        if (uiNeedsRedraw) {
          setState(() {
            _hideForFullscreen = updatedFullscreen;
            _openApps = updatedApps;
          });
        }
      }
    });
  }

  void _stopRadarLoop() {
    _radarTimer?.cancel();
    _radarTimer = null;
    setState(() {
      _openApps = [];
      _hideForFullscreen = false;
    });
  }

  @override
  void dispose() {
    _radarTimer?.cancel();
    _stopRadarLoop();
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

      _startRadarLoop();
    } else {
      await WallpaperController.sendCommand('MORPH|GALLERY');
      await WallpaperController.sendCommand('DOCK|DISABLE');

      _stopRadarLoop();
    }
  }

  Process? _cppEngine;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setPreventClose(true);

    _startEngine();
    _scanForWallpapers();
  }

  void _startEngine() async {
    try {
      final result = await Process.run('tasklist', []);

      if (result.stdout.toString().contains('WallpaperEngine.exe')) {
        print("C++ Engine is already running in the background. Reconnecting UI...");
      } else {
        _cppEngine = await Process.start('WallpaperEngine.exe', [], runInShell: false);
        print("Booted fresh C++ Engine.");
      }
    } catch (e) {
      print("Could not start C++ engine: $e");
    }
  }

  @override
  void onWindowClose() async {
    bool isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      _showPowerMenu();
    }
  }

  void _showPowerMenu() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Shutdown Options', style: TextStyle(color: Colors.white)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.wallpaper, color: Colors.blueAccent),
                title: const Text('Background Mode', style: TextStyle(color: Colors.white)),
                subtitle: const Text('Close UI and Taskbar. Keep Live Wallpaper running.', style: TextStyle(color: Colors.white54)),
                onTap: () {
                  exit(0);
                },
              ),
              const Divider(color: Colors.white24),
              ListTile(
                leading: const Icon(Icons.power_settings_new, color: Colors.redAccent),
                title: const Text('Total Shutdown', style: TextStyle(color: Colors.white)),
                subtitle: const Text('Close everything entirely.', style: TextStyle(color: Colors.white54)),
                onTap: () {
                  Process.runSync('taskkill', ['/F', '/IM', 'WallpaperEngine.exe']);
                  exit(0);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
          ],
        );
      },
    );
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
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: _isDockMode ? _buildDockUI() : _buildGalleryUI(),
    );
  }

  Widget _buildDockUI() {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      offset: _hideForFullscreen ? const Offset(0, 1.5) : const Offset(0, 0),
      child: Center(
        child: Center(
          child: _buildFullDockRow(),
        ),
      ),
    );
  }

  Widget _buildFullDockRow() {
    return Row(
      key: const ValueKey('full_dock'),
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // START MENU BUTTON
        IconButton(
          icon: const Icon(Icons.window, color: Colors.blueAccent, size: 30),
          tooltip: 'Start Menu',
          onPressed: () => WallpaperController.sendCommand('SYS|START_MENU'),
        ),
        const VerticalDivider(color: Colors.white24, indent: 20, endIndent: 20),

        // --- THE OVERFLOW-PROOF APP RADAR ---
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _openApps.isEmpty
                ? [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: SizedBox(
                        width: 24, height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
                      ),
                    )
                  ]
                : _openApps.asMap().entries.map((entry) {
                    int index = entry.key;
                    var app = entry.value;

                    bool isHovered = _hoveredIndex == index;
                    bool isAdjacent = _hoveredIndex != null && (_hoveredIndex! - index).abs() == 1;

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
                            waitDuration: const Duration(milliseconds: 500),
                            child: InkWell(
                              onTap: () {
                                WallpaperController.sendCommand('FOCUS|${app.id}');
                              },
                              borderRadius: BorderRadius.circular(6),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 44, height: 44,
                                    alignment: Alignment.center,
                                    child: app.iconPath.isNotEmpty
                                        ? Image.file(
                                            File(app.iconPath), width: 32, height: 32,
                                            key: ValueKey(app.iconPath),
                                            errorBuilder: (c, e, s) => const Icon(Icons.window, color: Colors.white),
                                          )
                                        : const Icon(Icons.window, color: Colors.white),
                                  ),
                                  const SizedBox(height: 4),
                                  Container(
                                    width: 3, height: 3,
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
            ),
          ),
        ),
        const VerticalDivider(color: Colors.white24, indent: 20, endIndent: 20),

        if (utility) const UtilityController(),

        // --- NEW: COLLAPSE BUTTON ---
        IconButton(
          icon: const Icon(Icons.unfold_less, color: Colors.white70, size: 26),
          tooltip: 'Collapse Taskbar',
          onPressed: () => setState(() => _isMinimized = true),
        ),

        // EXPAND TO GALLERY BUTTON
        IconButton(
          icon: const Icon(Icons.open_in_full, color: Colors.blueAccent, size: 30),
          tooltip: 'Expand to Gallery',
          onPressed: _toggleMorph,
        ),
      ],
    );
  }

  Widget _buildGalleryUI() {
    return Container(
      color: const Color(0xFF1E1E1E),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Live Wallpaper Engine'),
          centerTitle: true,
          backgroundColor: Colors.black87,
          leading: IconButton(
            icon: const Icon(Icons.minimize),
            tooltip: 'Morph to Taskbar',
            onPressed: _toggleMorph,
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.power_settings_new, color: Colors.redAccent, size: 26),
              tooltip: 'Power Options',
              onPressed: _showPowerMenu,
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Rescan Folder',
              onPressed: _scanForWallpapers,
            ),
            IconButton(
              icon: Icon(
                Icons.wifi,
                color: utility ? Colors.green : Colors.white,
                size: 28,
              ),
              tooltip: 'Utility Menu',
              onPressed: () => setState(() => utility = !utility),
            ),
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