import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/database.dart';
import '../data/device_links.dart';
import '../data/shop_network.dart';
import '../data/tickets_repository.dart';
import '../main_startup.dart';
import '../shell/app_access.dart';
import 'host_photos.dart';
import 'mobile_ticket_page.dart';

/// The phone app: link once, sign in once, then work tickets.
class MobileApp extends StatelessWidget {
  const MobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Peaks Fix',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1B6B5A),
        useMaterial3: true,
      ),
      home: const MobileRoot(),
    );
  }
}

enum _Phase { loading, unlinked, error, signIn, ready }

class MobileRoot extends StatefulWidget {
  const MobileRoot({super.key});

  @override
  State<MobileRoot> createState() => _MobileRootState();
}

class _MobileRootState extends State<MobileRoot> with WidgetsBindingObserver {
  _Phase _phase = _Phase.loading;
  NetworkSettings _settings = const NetworkSettings();
  String _error = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<bool> _alive() async {
    try {
      await AppDatabase.instance
          .readSetting('staff_roster', '')
          .timeout(const Duration(seconds: 6));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Android drops idle sockets while the app is in the background, so
  /// reconnect quietly when the old connection is no longer usable.
  Future<void> _ensureConnected() async {
    if (await _alive()) return;
    final problem = await _open();
    if (problem != null) throw StateError(problem);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_phase != _Phase.signIn && _phase != _Phase.ready) return;
    () async {
      if (await _alive()) return;
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      await _start();
    }();
  }

  Future<String?> _open() async {
    try {
      return await openConfiguredDatabase(_settings);
    } catch (error) {
      return 'Something went wrong connecting: $error';
    }
  }

  Future<void> _start() async {
    setState(() => _phase = _Phase.loading);
    _settings = await NetworkSettings.load();
    if (_settings.deviceToken.isEmpty) {
      setState(() => _phase = _Phase.unlinked);
      return;
    }
    final problem = await _open();
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _error = problem;
        _phase = _Phase.error;
      });
      return;
    }
    setState(() => _phase = _settings.signedIn ? _Phase.ready : _Phase.signIn);
  }

  Future<void> _link(ParsedDeviceLink link) async {
    _settings = NetworkSettings(
      mode: NetworkMode.client,
      port: link.port,
      hostAddress: link.host,
      deviceToken: link.token,
      staffId: link.staffId,
      staffName: link.staffName,
    );
    await _settings.save();
    await _start();
  }

  Future<void> _unlink() async {
    _settings = const NetworkSettings();
    await _settings.save();
    setState(() => _phase = _Phase.unlinked);
  }

  Future<void> _signedIn() async {
    _settings = _settings.copyWith(signedIn: true);
    await _settings.save();
    setState(() => _phase = _Phase.ready);
  }

  Future<void> _signOut() async {
    _settings = _settings.copyWith(signedIn: false);
    await _settings.save();
    setState(() => _phase = _Phase.signIn);
  }

  @override
  Widget build(BuildContext context) {
    switch (_phase) {
      case _Phase.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case _Phase.unlinked:
        return LinkScreen(onLink: _link);
      case _Phase.error:
        return Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.cloud_off, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    "Can't reach the shop",
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$_error\n\nCheck that Tailscale is on and the shop PC is '
                    'running.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    key: const Key('mobile-retry'),
                    onPressed: _start,
                    child: const Text('Try again'),
                  ),
                  TextButton(
                    key: const Key('mobile-unlink'),
                    onPressed: _unlink,
                    child: const Text('Unlink this device'),
                  ),
                ],
              ),
            ),
          ),
        );
      case _Phase.signIn:
        return SignInScreen(
          staffId: _settings.staffId,
          staffName: _settings.staffName,
          onSignedIn: _signedIn,
          onUnlink: _unlink,
          ensureConnected: _ensureConnected,
        );
      case _Phase.ready:
        return MobileTicketList(
          repository: DriftTicketsRepository(AppDatabase.instance),
          photos: HostPhotos(_settings),
          staffName: _settings.staffName,
          onSignOut: _signOut,
        );
    }
  }
}

class LinkScreen extends StatefulWidget {
  const LinkScreen({super.key, required this.onLink});

  final Future<void> Function(ParsedDeviceLink link) onLink;

  @override
  State<LinkScreen> createState() => _LinkScreenState();
}

class _LinkScreenState extends State<LinkScreen> {
  final _text = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _text.text = data!.text!;
  }

  Future<void> _scan() async {
    final text = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _ScanPage()),
    );
    if (text == null) return;
    _text.text = text;
    _submit();
  }

  void _submit() {
    final link = parseDeviceLink(_text.text);
    if (link == null) {
      setState(() => _problem = "That isn't a valid Device Link.");
      return;
    }
    widget.onLink(link);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Link this phone',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Ask your admin for your Device Link, then paste it here. '
                'You only need to do this once.',
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('mobile-link-field'),
                controller: _text,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: 'Device Link',
                  errorText: _problem,
                  suffixIcon: IconButton(
                    tooltip: 'Paste',
                    icon: const Icon(Icons.paste),
                    onPressed: _paste,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('mobile-link-scan'),
                onPressed: _scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan QR code'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('mobile-link-submit'),
                onPressed: _submit,
                child: const Text('Link'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
  );
  bool _done = false;
  String _hint = 'Point the camera at the QR code. Hold steady, about 20 cm '
      'from the screen.';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _found(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final value = code.rawValue;
      if (value == null) continue;
      if (parseDeviceLink(value) != null) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
      setState(() => _hint = "That QR code isn't a Peaks Fix Device Link.");
    }
  }

  Future<void> _fromPhoto() async {
    final shot = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (shot == null) return;
    final capture = await _controller.analyzeImage(shot.path);
    if (!mounted) return;
    if (capture == null || capture.barcodes.isEmpty) {
      setState(() => _hint = 'No QR code found in that picture.');
      return;
    }
    _found(capture);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan your Device Link'),
        actions: [
          IconButton(
            tooltip: 'Flashlight',
            icon: const Icon(Icons.flashlight_on),
            onPressed: _controller.toggleTorch,
          ),
          IconButton(
            tooltip: 'Use a saved picture',
            icon: const Icon(Icons.photo_library),
            onPressed: _fromPhoto,
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _found,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'The camera is not available. Allow camera access in '
                  'Settings, or paste the link instead.\n'
                  '(${error.errorCode.name})',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: Colors.black54,
              padding: const EdgeInsets.all(16),
              child: Text(
                _hint,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({
    super.key,
    required this.staffId,
    required this.staffName,
    required this.onSignedIn,
    required this.onUnlink,
    required this.ensureConnected,
  });

  final String staffId;
  final String staffName;
  final Future<void> Function() onSignedIn;
  final Future<void> Function() onUnlink;
  final Future<void> Function() ensureConnected;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _password = TextEditingController();
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    try {
      await _attempt().timeout(const Duration(seconds: 30));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = "Couldn't sign in: $error";
      });
    }
  }

  Future<void> _attempt() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    await widget.ensureConnected();
    final accounts = await loadStaffAccounts(AppDatabase.instance);
    final matches = accounts.where((a) => a.id == widget.staffId);
    final ok =
        matches.isNotEmpty && matches.first.checkPassword(_password.text);
    if (!mounted) return;
    if (ok) {
      await widget.onSignedIn();
    } else {
      setState(() {
        _busy = false;
        _problem = matches.isEmpty
            ? 'This employee no longer exists. Ask for a new link.'
            : 'Wrong password.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Hi ${widget.staffName}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('mobile-password'),
                controller: _password,
                obscureText: true,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: 'Password',
                  errorText: _problem,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('mobile-sign-in'),
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Sign in'),
              ),
              TextButton(
                onPressed: widget.onUnlink,
                child: const Text('Not you? Unlink this device'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
