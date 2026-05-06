import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'dart:io';

import 'wallpaper_controller.dart'; // To send the final kill command to C++

class AppTrayController with TrayListener {
  // Singleton pattern for easy access
  static final AppTrayController _instance = AppTrayController._internal();
  factory AppTrayController() => _instance;
  AppTrayController._internal();

  Future<void> initSystemTray() async {
    trayManager.addListener(this);
    
    // FIX 1: Generate an absolute path to force Windows to find the icon
    String iconPath = '${Directory.current.path}\\windows\\runner\\resources\\app_icon.ico';
    await trayManager.setIcon(iconPath);

    // FIX 2: Explicitly set the tooltip to overwrite the "Alien Language" memory leak
    await trayManager.setToolTip('Live Wallpaper Engine');
    
    // Build the right-click menu
    Menu menu = Menu(
      items: [
        MenuItem(
          key: 'show_gallery',
          label: 'Show Wallpaper Gallery',
        ),
        MenuItem.separator(),
        MenuItem(
          key: 'exit_app',
          label: 'Exit Engine',
        ),
      ],
    );
    await trayManager.setContextMenu(menu);
  }

  // Handle right-click menu clicks
  // ... (Keep your initSystemTray function exactly the same) ...

  // 1. THE MISSING RIGHT-CLICK TRIGGER
  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu(); // This actually paints the menu on the screen!
  }

  // 2. THE UPGRADED LEFT-CLICK REVIVAL
  @override
  void onTrayIconMouseDown() async {
    bool isVisible = await windowManager.isVisible();
    if (!isVisible) {
      await windowManager.show();
      await windowManager.focus();   // Brings it to the very front
     }
  }

  // 3. THE MENU CLICKS (Keep this the same as before)
  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show_gallery') {
      await windowManager.show();
      await windowManager.restore();
      await windowManager.focus();
    } else if (menuItem.key == 'exit_app') {
      // 1. Tell C++ to bring the native taskbar back!
      await WallpaperController.sendCommand('DOCK|DISABLE');
      
      // 2. Add a tiny delay to ensure the pipe command sends
      await Future.delayed(const Duration(milliseconds: 200));
      
      // 3. Force kill the Flutter app
      exit(0); 
    }
  }
}

  // Handle double-clicking the tray icon
  @override
  void onTrayIconMouseDown() async {
    await windowManager.show();
    await windowManager.focus();
  }
