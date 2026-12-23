import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

const int kPort = 45678;
const int kSampleRate = 16000;
const List<int> kDing = [68, 73, 78, 71];

void main() => runApp(const WalkieApp());

class WalkieHandler extends BaseAudioHandler {
  final Future<void> Function() onToggle;
  Timer? _reset;
  WalkieHandler(this.onToggle) {
    _normal();
    playbackState.add(PlaybackState(
      controls: [MediaControl.pause],
      systemActions: const {
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
      },
      processingState: AudioProcessingState.ready,
      playing: true,
    ));
  }

  void _normal() {
    mediaItem.add(const MediaItem(
      id: 'walkie',
      title: 'Walkie-Talkie',
      artist: 'Press headset button to talk',
    ));
  }

  void showCall() {
    mediaItem.add(const MediaItem(
      id: 'walkie',
      title: 'Someone is calling!',
      artist: 'Open the app and talk',
    ));
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 6), _normal);
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) => onToggle();
  @override
  Future<void> play() => onToggle();
  @override
  Future<void> pause() => onToggle();
}

class WalkieApp extends StatelessWidget {
  const WalkieApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: const TalkScreen(),
      );
}

class TalkScreen extends StatefulWidget {
  const TalkScreen({super.key});
  @override
  State<TalkScreen> createState() => _TalkScreenState();
}

class _TalkScreenState extends State<TalkScreen> {
  final _recorder = AudioRecorder();
  RawDatagramSocket? _socket;
  StreamSubscription<List<int>>? _sub;
  WalkieHandler? _handler;
  final Set<String> _myIps = {};
  final Set<InternetAddress> _targets = {};
  bool _talking = false;
  bool _busy = false;
  DateTime _lastDing = DateTime(2000);

  final List<int> _pending = [];
  bool _playing = false;
  DateTime _lastVoice = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _setup();
  }

  Future<void> _findNetworks() async {
    _myIps.clear();
    _targets.clear();
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final net in list) {
      for (final a in net.addresses) {
        _myIps.add(a.address);
        final p = a.address.split('.');
        _targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
      }
    }
  }

  bool _isDing(List<int> d) =>
      d.length == 4 &&
      d[0] == kDing[0] &&
      d[1] == kDing[1] &&
      d[2] == kDing[2] &&
      d[3] == kDing[3];

  void _playDing() {
    final n = (kSampleRate * 0.5).toInt();
    final samples = List<int>.generate(n, (i) {
      final t = i / kSampleRate;
      final fade = 1 - i / n;
      return (sin(2 * pi * 880 * t) * 18000 * fade).toInt();
    });
    FlutterPcmSound.feed(PcmArrayInt16.fromList(samples));
  }

  void _onVoice(Uint8List raw) {
    final now = DateTime.now();
    if (now.difference(_lastVoice).inMilliseconds > 400) {
      _playing = false;
      _pending.clear();
    }
    _lastVoice = now;
    final copy = Uint8List.fromList(raw);
    final samples = copy.buffer.asInt16List(0, copy.length ~/ 2);
    if (_playing) {
      FlutterPcmSound.feed(PcmArrayInt16.fromList(samples));
      return;
    }
    _pending.addAll(samples);
    if (_pending.length >= 4000) {
      FlutterPcmSound.feed(PcmArrayInt16.fromList(List<int>.from(_pending)));
      _pending.clear();
      _playing = true;
    }
  }

  Future<void> _setup() async {
    await Permission.microphone.request();
    await Permission.notification.request();
    _handler = await AudioService.init<WalkieHandler>(
      builder: () => WalkieHandler(_toggle),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.walkie.talkie.channel',
        androidNotificationChannelName: 'Walkie-Talkie',
        androidStopForegroundOnPause: false,
      ),
    );
    FlutterPcmSound.setup(sampleRate: kSampleRate, channelCount: 1);
    await _findNetworks();
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kPort);
    _socket!.broadcastEnabled = true;
    _socket!.listen((event) {
      if (event == RawSocketEvent.read) {
        final d = _socket!.receive();
        if (d == null || _myIps.contains(d.address.address)) return;
        if (_isDing(d.data)) {
          _playDing();
          _handler?.showCall();
        } else {
          _onVoice(d.data);
        }
      }
    });
    await Permission.ignoreBatteryOptimizations.request();
  }

  Future<void> _sendDing() async {
    final now = DateTime.now();
    if (now.difference(_lastDing).inSeconds < 3) return;
    _lastDing = now;
    await _findNetworks();
    for (final target in _targets) {
      try {
        _socket?.send(kDing, target, kPort);
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Call sent'), duration: Duration(seconds: 1)),
      );
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    _busy = true;
    try {
      if (_talking) {
        await _stopTalking();
      } else {
        await _startTalking();
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _startTalking() async {
    if (_talking) return;
    if (mounted) setState(() => _talking = true);
    await _findNetworks();
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: kSampleRate,
      numChannels: 1,
    ));
    _sub = stream.listen((chunk) {
      if (!_talking) return;
      for (final target in _targets) {
        try {
          _socket?.send(chunk, target, kPort);
        } catch (_) {}
      }
    });
  }

  Future<void> _stopTalking() async {
    if (mounted) setState(() => _talking = false);
    await _sub?.cancel();
    _sub = null;
    await _recorder.stop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            GestureDetector(
              onTapDown: (_) {
                if (!_talking) _toggle();
              },
              onTapUp: (_) {
                if (_talking) _toggle();
              },
              onTapCancel: () {
                if (_talking) _toggle();
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: _talking ? 190 : 200,
                height: _talking ? 190 : 200,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: _talking
                        ? [const Color(0xFFFB7185), const Color(0xFFE11D48)]
                        : [const Color(0xFF38BDF8), const Color(0xFF2563EB)],
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  _talking ? 'TALKING' : 'HOLD TO TALK',
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              onPressed: _sendDing,
              icon: const Icon(Icons.notifications_active),
              label: const Text('CALL'),
              style: ElevatedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 36, vertical: 16),
                textStyle: const TextStyle(fontSize: 18),
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Headset button: press once to talk, again to stop',
              style: TextStyle(color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }
}
