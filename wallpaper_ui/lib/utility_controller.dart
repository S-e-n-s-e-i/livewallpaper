import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:volume_controller/volume_controller.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:wallpaper_ui/wallpaper_controller.dart';

class UtilityController extends StatefulWidget {
  const UtilityController({super.key});

  @override
  State<UtilityController> createState() => _UtilityControllerState();
}

class _UtilityControllerState extends State<UtilityController> {
  // Logic States
  String _time = "";
  int _battery = 100;
  double _volume = 0.5;
  ConnectivityResult _connection = ConnectivityResult.none;
  
  late Timer _timer;
  final Battery _batteryProvider = Battery();
  final Connectivity _connectivity = Connectivity();
  StreamSubscription? _connectivitySub;

  @override
  void initState() {
    super.initState();
    _initHardware();
  }

  void _initHardware() {
    // 1. Time Update
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) setState(() => _time = DateFormat('HH:mm').format(DateTime.now()));
    });

    // 2. Battery Status
    _batteryProvider.batteryLevel.then((level) {
      if (mounted) setState(() => _battery = level);
    });

    // 3. Volume Status
    VolumeController().listener((val) {
      if (mounted) setState(() => _volume = val);
    });

    // 4. Network Status
    _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
       // connectivity_plus returns a list in newer versions
       if (mounted) setState(() => _connection = results.first);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _connectivitySub?.cancel();
    VolumeController().removeListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => WallpaperController.sendCommand('SYS|ACTION_CENTER'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildNetworkIcon(),
            const SizedBox(width: 15),
            _buildVolumeIcon(),
            const SizedBox(width: 15),
            _buildBatteryIcon(),
            const VerticalDivider(color: Colors.white24, indent: 5, endIndent: 5),
            Text(_time, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkIcon() {
    IconData icon = Icons.wifi_off;
    if (_connection == ConnectivityResult.wifi) icon = Icons.wifi;
    if (_connection == ConnectivityResult.mobile) icon = Icons.signal_cellular_alt;
    if (_connection == ConnectivityResult.ethernet) icon = Icons.settings_ethernet;
    return Icon(icon, color: Colors.white70, size: 20);
  }

  Widget _buildVolumeIcon() {
    IconData icon = Icons.volume_up;
    if (_volume == 0) icon = Icons.volume_off;
    else if (_volume < 0.5) icon = Icons.volume_down;
    return Icon(icon, color: Colors.white70, size: 20);
  }

  Widget _buildBatteryIcon() {
    return Row(
      children: [
        Icon(Icons.battery_4_bar, color: _battery < 20 ? Colors.redAccent : Colors.greenAccent, size: 20),
        const SizedBox(width: 4),
        Text("$_battery%", style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ],
    );
  }
}


/*IconButton(
          icon: const Icon(Icons.wifi, color: Colors.white, size: 28),
          tooltip: 'Action Center',
          onPressed: () => WallpaperController.sendCommand('SYS|ACTION_CENTER'),
        ),*/