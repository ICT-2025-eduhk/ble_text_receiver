import 'dart:convert';
import 'dart:developer';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BLE Text Receiver',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const MyHomePage(title: 'BLE Text Receiver'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> with WidgetsBindingObserver {
  // Bluetooth status related variables
  String _adapterName = 'Unknown';
  bool _permissionsGranted = true; // Temporarily assume permissions granted
  bool _isBluetoothOn = false;
  String? _errorMessage;
  
  // Scanning related states
  bool _isScanning = false;
  List<ScanResult> _scanResults = [];
  // Service UUIDs for filtering (Device Information Service)
  final List<Guid> _serviceUuids = [Guid('0000180a-0000-1000-8000-00805f9b34fb')];
  
  // Connection related states
  BluetoothDevice? _connectedDevice;
  String _connectionStatus = '';
  bool _isConnecting = false;
  
  // Data reception related states
  String _receivedText = ''; // Used to store received text data
  BluetoothCharacteristic? _targetCharacteristic; // Target characteristic
  bool _isNotifying = false; // Notification status
  
  // Error log related states
  String _errorLog = ''; // Used to store detailed error logs

  // App lifecycle related
  bool _wasInBackground = false;

  @override
  void initState() {
    super.initState();
    // Add app lifecycle observer
    WidgetsBinding.instance.addObserver(this);
    
    // Request permissions when app starts
    _requestPermissions();
    // Listen for Bluetooth state changes
    _listenToBluetoothState();
  }

  @override
  void dispose() {
    // Remove app lifecycle observer
    WidgetsBinding.instance.removeObserver(this);
    
    // Ensure scanning stops when component is destroyed
    _stopScan();
    // Disconnect from device
    _disconnectDevice();
    
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    
    switch (state) {
      case AppLifecycleState.resumed:
        // App returned to foreground
        _logError('App returned to foreground', showSnackBar: false, errorType: 'Info');
        if (_wasInBackground && _permissionsGranted) {
          // If previously in background and has permissions, resume Bluetooth state listening and try to get adapter info
          _listenToBluetoothState();
          _getAdapterInfo();
        }
        _wasInBackground = false;
        break;
      case AppLifecycleState.inactive:
        // App is in inactive state
        _logError('App is in inactive state', showSnackBar: false, errorType: 'Info');
        break;
      case AppLifecycleState.paused:
        // App entered background
        _logError('App entered background', showSnackBar: false, errorType: 'Info');
        _stopScan(); // Stop scanning when app enters background
        _wasInBackground = true;
        break;
      case AppLifecycleState.detached:
        // App is about to terminate
        _logError('App is about to terminate', showSnackBar: false, errorType: 'Info');
        _stopScan();
        _disconnectDevice();
        break;
      case AppLifecycleState.hidden:
        // App is in hidden state
        _logError('App is in hidden state', showSnackBar: false, errorType: 'Info');
        _stopScan(); // Stop scanning when app is hidden
        _wasInBackground = true;
        break;
    }
  }

  // Request permissions - simplified version, temporarily skip actual permission request
  Future<void> _requestPermissions() async {
    try {
      // Temporarily assume permissions granted
      setState(() {
          _permissionsGranted = true;
          if (kDebugMode) {
            print('Assumed permissions granted');
          }
        });
      
      // Directly get Bluetooth adapter info
      _getAdapterInfo();
    } catch (e, stackTrace) {
      final errorMessage = 'Permission handling error';
      setState(() {
        _errorMessage = '$errorMessage: ${e.toString()}';
      });
      _logError('$errorMessage: ${e.toString()}\nStack trace: $stackTrace', 
          errorType: 'PermissionError');
    }
  }

  // Listen for Bluetooth state changes
  void _listenToBluetoothState() {
    try {
      FlutterBluePlus.adapterState.listen((state) {
        setState(() {
          _isBluetoothOn = state == BluetoothAdapterState.on;
          if (!_isBluetoothOn) {
            _errorMessage = 'Please turn on Bluetooth to use this app';
            _logError('Bluetooth is off, state: $state', 
                errorType: 'BluetoothStateError');
            _stopScan(); // Stop scanning when Bluetooth is off
            _disconnectDevice(); // Disconnect when Bluetooth is off
          } else if (_permissionsGranted) {
            _errorMessage = null;
            _getAdapterInfo();
          }
        });
      }).onError((error) {
        _logError('Failed to listen to Bluetooth state: $error', 
            errorType: 'BluetoothListenerError');
      });
    } catch (e) {
      _logError('Failed to set up Bluetooth state listener: $e', 
          errorType: 'BluetoothListenerSetupError');
    }
  }

  // Get Bluetooth adapter information
  Future<void> _getAdapterInfo() async {
    try {
      if (await FlutterBluePlus.isSupported) {
        // Use correct method to get adapter name
        final adapterName = await FlutterBluePlus.adapterName;
        setState(() {
          _adapterName = adapterName;
        });
      } else {
        final errorMsg = 'Your device does not support BLE functionality';
        setState(() {
          _errorMessage = errorMsg;
        });
        _logError(errorMsg, errorType: 'BLEUnsupportedError');
      }
    } catch (e, stackTrace) {
      final errorMsg = 'Failed to get Bluetooth adapter information';
      setState(() {
        _errorMessage = '$errorMsg: ${e.toString()}';
      });
      _logError('$errorMsg: ${e.toString()}\nStack trace: $stackTrace', 
          errorType: 'AdapterInfoError');
    }
  }

  // Start scanning for BLE devices
  void _startScan() async {
    // Check Bluetooth status and permissions
    if (!_isBluetoothOn) {
      _showErrorDialog('Bluetooth Not Enabled', 'Please turn on Bluetooth before scanning');
      _logError('Scan failed: Bluetooth not enabled', 
          showSnackBar: false, // Already shown via dialog, no need for SnackBar
          errorType: 'BluetoothOffError');
      return;
    }

    if (!_permissionsGranted) {
      _showErrorDialog('Insufficient Permissions', 'Please grant necessary permissions before scanning');
      _logError('Scan failed: Insufficient permissions', 
          showSnackBar: false, // Already shown via dialog, no need for SnackBar
          errorType: 'PermissionDeniedError');
      return;
    }

    try {
      // Stop previous scan if any
      await _stopScan();
      
      setState(() {
        _isScanning = true;
        _scanResults.clear();
        _errorMessage = null;
      });

      _logError('Starting BLE device scan...', showSnackBar: false, errorType: 'Info');

      // Start scanning with timeout of 10 seconds and service UUID filtering
      FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 10),
        withServices: _serviceUuids,
      );

      // Listen for scan results
      FlutterBluePlus.scanResults.listen((results) {
        try {
          setState(() {
            // Use Set to deduplicate, avoid adding the same device repeatedly
            final uniqueResults = <ScanResult>{};
            for (var result in results) {
              // Check if this device is already included
              if (!uniqueResults.any((r) => r.device.remoteId == result.device.remoteId)) {
                uniqueResults.add(result);
              }
            }
            _scanResults = uniqueResults.toList();
          });
        } catch (e) {
          _logError('Error processing scan results: $e', 
              errorType: 'ScanResultsError');
        }
      }).onDone(() {
        try {
          setState(() {
            _isScanning = false;
            if (_scanResults.isEmpty) {
              _errorMessage = 'No BLE devices found';
              _logError('Scan complete: No devices found', 
                  errorType: 'NoDevicesFound');
            } else {
              _logError('Scan complete: Found ${_scanResults.length} devices', 
                  showSnackBar: false, 
                  errorType: 'Info');
            }
          });
        } catch (e) {
          _logError('Error completing scan processing: $e', 
              errorType: 'ScanCompleteError');
        }
      });
    } catch (e, stackTrace) {
      setState(() {
        _isScanning = false;
        _errorMessage = 'Error during scanning';
      });
      _logError('Error during scanning: ${e.toString()}\nStack trace: $stackTrace', 
          errorType: 'ScanError');
    }
  }

  // Stop scanning
  Future<void> _stopScan() async {
    try {
      // Directly call stopScan() method
      await FlutterBluePlus.stopScan();
      setState(() {
        _isScanning = false;
      });
      _logError('Scan stopped', showSnackBar: false, errorType: 'Info');
    } catch (e) {
      // Use log instead of debugPrint, record to error log
      _logError('Error stopping scan: $e', 
          showSnackBar: false, // Non-critical error, don't show SnackBar
          errorType: 'StopScanError');
    }
  }

  // Connect to device
  Future<void> _connectToDevice(BluetoothDevice device) async {
    // If already connecting or already connected to this device, don't reconnect
    if (_isConnecting || (_connectedDevice != null && _connectedDevice!.remoteId == device.remoteId)) {
      return;
    }

    try {
      setState(() {
        _isConnecting = true;
        _connectionStatus = 'Connecting...';
        _receivedText = ''; // Clear previously received text
      });

      _logError('Starting connection to device: ${device.platformName}', 
          showSnackBar: false, 
          errorType: 'Info');

      // Disconnect previous connection if any
      await _disconnectDevice();

      // Connect to new device
      await device.connect(autoConnect: false);
      
      setState(() {
        _connectedDevice = device;
        _connectionStatus = 'Discovering services...';
      });
      _logError('Device connected successfully, starting service discovery', 
          showSnackBar: false, 
          errorType: 'Info');

      // Discover services
      await _discoverServicesAndEnableNotifications(device);
      
      setState(() {
        _isConnecting = false;
        _connectionStatus = 'Connected! Ready to receive data';
      });
      _logError('Service discovery and notification enabled successfully', 
          errorType: 'Info');

      // Listen for connection state changes
      device.connectionState.listen((state) {
        try {
          if (state == BluetoothConnectionState.disconnected) {
            setState(() {
              _connectedDevice = null;
              _connectionStatus = 'Device disconnected';
              _isNotifying = false;
              _targetCharacteristic = null;
            });
            _logError('Device disconnected', 
                errorType: 'ConnectionLost');
          }
        } catch (e) {
          _logError('Error listening to connection state changes: $e', 
              errorType: 'ConnectionStateError');
        }
      });
    } catch (e, stackTrace) {
      setState(() {
        _isConnecting = false;
        _connectionStatus = 'Connection failed';
      });
      
      // Differentiate between different error types
      String errorType = 'ConnectionError';
      String errorMsg = 'Failed to connect to device';
      
      if (e.toString().contains('timeout')) {
        errorType = 'TimeoutError';
        errorMsg = 'Connection timeout, please check if device is reachable';
      } else if (e.toString().contains('GATT')) {
        errorType = 'GattError';
        errorMsg = 'GATT error: ${e.toString()}';
      }
      
      _logError('$errorMsg\nDetailed error: ${e.toString()}\nStack trace: $stackTrace', 
          errorType: errorType);
      _showErrorDialog('Connection Error', errorMsg);
    }
  }
  
  // Discover services and enable notifications
  Future<void> _discoverServicesAndEnableNotifications(BluetoothDevice device) async {
    try {
      // Discover all services provided by the device
      _logError('Discovering device services...', 
          showSnackBar: false, 
          errorType: 'Info');
      final services = await device.discoverServices();
      
      _logError('Found ${services.length} services', 
          showSnackBar: false, 
          errorType: 'Info');
      
      // Find target service (Device Information Service)
      final targetServiceUuid = Guid('0000180a-0000-1000-8000-00805f9b34fb');
      final targetService = services.firstWhere(
        (service) => service.uuid == targetServiceUuid,
        orElse: () => throw Exception('Target service not found (0000180a)'),
      );
      
      _logError('Found target service: ${targetService.uuid}', 
          showSnackBar: false, 
          errorType: 'Info');
      
      // Find target characteristic (Manufacturer Name String)
      final targetCharacteristicUuid = Guid('00002a29-0000-1000-8000-00805f9b34fb');
      final targetCharacteristic = targetService.characteristics.firstWhere(
        (characteristic) => characteristic.uuid == targetCharacteristicUuid,
        orElse: () => throw Exception('Target characteristic not found (00002a29)'),
      );
      
      _logError('Found target characteristic: ${targetCharacteristic.uuid}', 
          showSnackBar: false, 
          errorType: 'Info');
      
      // Check if characteristic supports notifications
      if (!(targetCharacteristic.properties.notify || targetCharacteristic.properties.indicate)) {
        throw Exception('Target characteristic does not support notifications');
      }
      
      // Enable notifications
      await targetCharacteristic.setNotifyValue(true);
      
      setState(() {
        _targetCharacteristic = targetCharacteristic;
        _isNotifying = true;
      });
      
      _logError('Notifications successfully enabled', 
          showSnackBar: false, 
          errorType: 'Info');
      
      // Listen for data changes
      targetCharacteristic.onValueReceived.listen((value) {
        _handleReceivedData(value);
      }).onError((error) {
        _logError('Error listening to data reception: $error', 
            errorType: 'DataStreamError');
      });
      
    } catch (e, stackTrace) {
      final errorMsg = 'Service discovery or notification enablement failed';
      setState(() {
        _connectionStatus = errorMsg;
      });
      
      _logError('$errorMsg: ${e.toString()}\nStack trace: $stackTrace', 
          errorType: 'ServiceDiscoveryError');
      _showErrorDialog('Service Discovery Error', e.toString());
    }
  }
  
  // Handle received data
  void _handleReceivedData(List<int> value) {
    try {
      // Convert byte data to UTF-8 string
      final String receivedString = utf8.decode(value, allowMalformed: true);
      
      _logError('Data received: $receivedString', 
          showSnackBar: false, 
          errorType: 'DataReceived');
      
      setState(() {
        // Accumulate received text data
        _receivedText += receivedString;
      });
    } catch (e) {
      _logError('Data parsing error: $e', 
          errorType: 'DataParsingError');
    }
  }

  // Disconnect device
  Future<void> _disconnectDevice() async {
    if (_connectedDevice != null) {
      try {
        _logError('Starting device disconnection', 
            showSnackBar: false, 
            errorType: 'Info');
        
        // First disable notifications
        if (_targetCharacteristic != null && _isNotifying) {
          try {
            await _targetCharacteristic!.setNotifyValue(false);
            _logError('Notifications disabled', 
                showSnackBar: false, 
                errorType: 'Info');
          } catch (e) {
            _logError('Failed to disable notifications: $e', 
                showSnackBar: false, 
                errorType: 'NotificationDisableError');
          }
        }
        
        await _connectedDevice!.disconnect();
        setState(() {
          _connectedDevice = null;
          _connectionStatus = '';
          _targetCharacteristic = null;
          _isNotifying = false;
          _receivedText = ''; // Clear received text
        });
        
        _logError('Device disconnected successfully', 
            showSnackBar: false, 
            errorType: 'Info');
      } catch (e, stackTrace) {
        _logError('Error disconnecting: ${e.toString()}\nStack trace: $stackTrace', 
            errorType: 'DisconnectError');
        
        // Reset state even if error occurs
        setState(() {
          _connectedDevice = null;
          _connectionStatus = 'Disconnection failed, please retry';
          _targetCharacteristic = null;
          _isNotifying = false;
        });
      }
    }
  }

  // Show error dialog
  void _showErrorDialog(String title, String message) {
    // Ensure context is still available
    if (!context.mounted) return;
    
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }
  
  // Log error and show SnackBar notification
  void _logError(String errorMessage, {bool showSnackBar = true, String? errorType}) {
    // Generate complete error message with timestamp
    final timestamp = DateTime.now().toString();
    final fullErrorMessage = '$timestamp - ${errorType ?? 'Error'}: $errorMessage';
    
    // Log the error
    log(fullErrorMessage);
    
    // Update error log in UI
    setState(() {
      _errorLog = '$_errorLog\n$fullErrorMessage'.trim();
    });
    
    // Show SnackBar notification if needed
    if (showSnackBar && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMessage),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 3),
        ),
      );
    }
  }
  
  // 清除接收的文本数据
  void _clearReceivedText() {
    setState(() {
      _receivedText = '';
    });
    
    // 显示操作成功的提示
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('文本已清除'),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  // 清除错误日志
  void _clearErrorLog() {
    setState(() {
      _errorLog = '';
    });
    
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error log cleared'),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  // 可复用的信息卡片组件
  Widget _infoCard({
    required String title,
    required Widget content,
    Color? backgroundColor,
    Color? borderColor,
    double? padding,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 动态计算内边距
        final cardPadding = padding ?? (constraints.maxWidth < 400 ? 12.0 : 16.0);
        
        return Container(
          margin: EdgeInsets.only(bottom: 16.0),
          padding: EdgeInsets.all(cardPadding),
          decoration: BoxDecoration(
            color: backgroundColor ?? Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12.0),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(25),
                blurRadius: 4.0,
                offset: const Offset(0, 2),
              ),
            ],
            border: borderColor != null ? Border.all(color: borderColor) : null,
          ),
          width: double.infinity,
          child: Column(
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SizedBox(height: 8.0),
              content,
            ],
          ),
        );
      },
    );
  }

  // 根据屏幕尺寸返回适当的字体大小
  double _getResponsiveFontSize(BuildContext context, double baseSize) {
    final screenWidth = MediaQuery.of(context).size.width;
    
    if (screenWidth < 360) { // 小屏幕手机
      return baseSize * 0.85;
    } else if (screenWidth > 768) { // 平板或大屏幕
      return baseSize * 1.15;
    }
    return baseSize; // 标准手机尺寸
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 获取屏幕尺寸信息，用于响应式设计
        final mediaQuery = MediaQuery.of(context);
        final screenWidth = mediaQuery.size.width;
        final screenHeight = mediaQuery.size.height;
        
        // 动态计算内边距
        final paddingValue = screenWidth < 400 ? 12.0 : 16.0;
        
        return SafeArea(
          child: Scaffold(
            // 优化的AppBar
            appBar: AppBar(
              backgroundColor: Theme.of(context).colorScheme.inversePrimary,
              title: Center(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: _getResponsiveFontSize(context, 18.0),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              actions: [
                IconButton(
                  icon: Icon(Icons.info_outline),
                  onPressed: () {
                    if (context.mounted) {
                      showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text('About App'),
                          content: Text(
                            'BLE Text Receiver\nVersion 1.0.0\n\nUsed to receive text data from BLE devices.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text('OK'),
                            ),
                          ],
                        ),
                      );
                    }
                  },
                  tooltip: '关于',
                ),
              ],
              automaticallyImplyLeading: false, // 不显示返回按钮
            ),
            
            body: Container(
              width: screenWidth,
              height: screenHeight - kToolbarHeight - mediaQuery.padding.top,
              padding: EdgeInsets.all(paddingValue),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    // Show Bluetooth status
                    _infoCard(
                      title: 'Bluetooth Status',
                      content: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _isBluetoothOn ? Icons.bluetooth : Icons.bluetooth_disabled,
                            color: _isBluetoothOn ? Colors.blue : Colors.red,
                            size: 32.0,
                          ),
                          SizedBox(width: 8.0),
                          Text(
                            _isBluetoothOn ? 'Enabled' : 'Disabled',
                            style: TextStyle(
                              color: _isBluetoothOn ? Colors.blue : Colors.red,
                              fontSize: _getResponsiveFontSize(context, 18.0),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    
                    // Show device information
                    _infoCard(
                      title: 'Device Information',
                      content: Text(
                        'Bluetooth Adapter Name: $_adapterName',
                        style: TextStyle(
                          fontSize: _getResponsiveFontSize(context, 16.0),
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    
                    // Show permission status
                    _infoCard(
                      title: 'Permission Status',
                      content: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _permissionsGranted ? Icons.check_circle : Icons.error,
                            color: _permissionsGranted ? Colors.green : Colors.red,
                            size: 24.0,
                          ),
                          SizedBox(width: 8.0),
                          Text(
                            _permissionsGranted ? 'Permissions granted' : 'Please grant required permissions',
                            style: TextStyle(
                              color: _permissionsGranted ? Colors.green : Colors.red,
                              fontSize: _getResponsiveFontSize(context, 16.0),
                            ),
                          ),
                        ],
                      ),
                    ),
                    
                    // 连接状态显示
                    if (_connectionStatus.isNotEmpty)
                      Container(
                        margin: EdgeInsets.only(bottom: 16.0),
                        padding: EdgeInsets.all(paddingValue),
                        decoration: BoxDecoration(
                          color: _connectionStatus.contains('成功') 
                              ? Colors.green.withAlpha(25)
                              : _connectionStatus.contains('失败')
                              ? Colors.red.withAlpha(25)
                              : Colors.yellow.withAlpha(25),
                          borderRadius: BorderRadius.circular(12.0),
                          border: Border.all(
                            color: _connectionStatus.contains('成功')
                                ? Colors.green
                                : _connectionStatus.contains('失败')
                                ? Colors.red
                                : Colors.yellow,
                          ),
                        ),
                        width: double.infinity,
                        child: Text(
                          _connectionStatus,
                          style: TextStyle(
                            color: _connectionStatus.contains('成功')
                                ? Colors.green
                                : _connectionStatus.contains('失败')
                                ? Colors.red
                                : Colors.black,
                            fontSize: _getResponsiveFontSize(context, 16.0),
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    
                    // 连接的设备信息
                    if (_connectedDevice != null)
                      _infoCard(
                        title: 'Currently Connected Device',
                        backgroundColor: Colors.blue.withAlpha(25),
                        borderColor: Colors.blue,
                        content: Column(
                          children: [
                            Text(
                              'Name: ${_connectedDevice!.platformName.isNotEmpty ? _connectedDevice!.platformName : 'Unknown Device'}',
                              style: TextStyle(
                                fontSize: _getResponsiveFontSize(context, 16.0),
                              ),
                            ),
                            Text(
                              'ID: ${_connectedDevice!.remoteId}',
                              style: TextStyle(
                                fontSize: _getResponsiveFontSize(context, 14.0),
                              ),
                            ),
                            SizedBox(height: 8.0),
                            Text(
                              'Notification Status: ${_isNotifying ? 'Enabled' : 'Disabled'}',
                              style: TextStyle(
                                color: _isNotifying ? Colors.green : Colors.red,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            SizedBox(height: 8.0),
                            ElevatedButton(
                              onPressed: _disconnectDevice,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.red,
                              ),
                              child: Text('Disconnect'),
                            ),
                          ],
                        ),
                      ),
                    
                    // 文本接收区域
                    Container(
                      margin: EdgeInsets.only(bottom: 16.0),
                      padding: EdgeInsets.all(paddingValue),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(12.0),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(25),
                            blurRadius: 4.0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      width: double.infinity,
                      // 自适应高度
                      height: screenWidth < 400 ? 150 : 200,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 标题和清除按钮使用Row布局
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Received Text:',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              ElevatedButton(
                                onPressed: _clearReceivedText,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.orange,
                                  padding: EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                                ),
                                child: Text('Clear Text'),
                              ),
                            ],
                          ),
                          SizedBox(height: 8.0),
                          // 使用Expanded和SingleChildScrollView确保文本可滚动且不溢出
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: Text(
                                _receivedText.isNotEmpty ? _receivedText : 'Waiting for data...',
                                style: TextStyle(
                                  fontSize: _getResponsiveFontSize(context, 16.0),
                                  fontFamily: 'monospace',
                                  color: _receivedText.isEmpty ? Colors.grey : Colors.black,
                                ),
                                textAlign: TextAlign.left,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    
                    // 错误日志显示区域
                    Container(
                      margin: EdgeInsets.only(bottom: 16.0),
                      padding: EdgeInsets.all(paddingValue),
                      decoration: BoxDecoration(
                        color: Colors.grey[900],
                        borderRadius: BorderRadius.circular(12.0),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(25),
                            blurRadius: 4.0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      width: double.infinity,
                      // 自适应高度
                      height: screenWidth < 400 ? 120 : 150,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Error Log:',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
                          ),
                          SizedBox(height: 8.0),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: TextField(
                                controller: TextEditingController(text: _errorLog.isNotEmpty ? _errorLog : 'No error records'),
                                style: TextStyle(
                                  fontSize: _getResponsiveFontSize(context, 12.0),
                                  fontFamily: 'monospace',
                                  color: _errorLog.isEmpty ? Colors.grey : Colors.white,
                                ),
                                maxLines: null,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    
                    // 使用Wrap组件实现按钮的自适应布局
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12.0,
                      runSpacing: 12.0,
                      children: [
                        // 扫描按钮
                        ElevatedButton(
                          onPressed: _isScanning ? null : _startScan,
                          style: ElevatedButton.styleFrom(
                            padding: EdgeInsets.symmetric(horizontal: 32.0, vertical: 12.0),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8.0),
                            ),
                          ),
                          child: _isScanning
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 20.0,
                                      height: 20.0,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2.0,
                                      ),
                                    ),
                                    SizedBox(width: 8.0),
                                    Text('Scanning...'),
                                  ],
                                )
                              : Text('Scan BLE Devices'),
                        ),
                        
                        // 刷新状态按钮
                        ElevatedButton(
                          onPressed: () {
                            _requestPermissions();
                            if (_permissionsGranted) {
                              _getAdapterInfo();
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8.0),
                            ),
                          ),
                          child: Text('Refresh Status'),
                        ),
                      ],
                    ),
                    
                    SizedBox(height: 16.0),
                    
                    // 设备列表标题
                    Text(
                      'Discovered Devices (${_scanResults.length})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    SizedBox(height: 8.0),
                    
                    // 设备列表 - 使用Expanded确保不溢出
                    Container(
                      // 自适应高度
                      height: screenWidth < 400 ? 200 : 300,
                      margin: EdgeInsets.only(bottom: 16.0),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(12.0),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(25),
                            blurRadius: 4.0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: _scanResults.isNotEmpty
                          ? ListView.builder(
                              itemCount: _scanResults.length,
                              itemBuilder: (context, index) {
                                final result = _scanResults[index];
                                final device = result.device;
                                final isConnected = _connectedDevice?.remoteId == device.remoteId;
                                
                                return ListTile(
                                  leading: Icon(
                                    isConnected ? Icons.bluetooth_connected : Icons.bluetooth_searching,
                                    color: isConnected ? Colors.green : Colors.blue,
                                  ),
                                  title: Text(
                                    device.platformName.isNotEmpty ? device.platformName : 'Unknown Device',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  subtitle: Text(device.remoteId.toString()),
                                  trailing: Text('${result.rssi} dBm'),
                                  onTap: () => _connectToDevice(device),
                                  enabled: !_isConnecting && !isConnected,
                                  tileColor: isConnected ? Colors.green.withAlpha(25) : null,
                                );
                              },
                            )
                          : _isScanning
                              ? const Center(
                                  child: CircularProgressIndicator(),
                                )
                              : const Center(
                                  child: Text('No devices found, please click scan button'),
                                ),
                    ),
                    
                    // 显示错误信息（如果有）
                    if (_errorMessage != null && !_isScanning)
                      Container(
                        padding: EdgeInsets.all(paddingValue),
                        margin: EdgeInsets.only(bottom: 16.0),
                        decoration: BoxDecoration(
                          color: Colors.red.withAlpha(25),
                          border: Border.all(color: Colors.red),
                          borderRadius: BorderRadius.circular(8.0),
                        ),
                        width: double.infinity,
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(
                            color: Colors.red,
                            fontSize: _getResponsiveFontSize(context, 14.0),
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    
                    // 清除错误日志按钮
                    if (_errorLog.isNotEmpty)
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton(
                            onPressed: _clearErrorLog,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.grey,
                              padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 10.0),
                            ),
                            child: Text('Clear Log'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
