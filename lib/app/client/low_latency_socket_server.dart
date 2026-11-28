import 'dart:io';
import 'dart:typed_data';

import 'package:synergy_client_dart/synergy_client_dart.dart';

/// Instance-based low-latency Synergy [ServerInterface] with TCP_NODELAY
/// and length-prefixed packet framing.
class LowLatencySocketServer implements ServerInterface {
  final String serverIp;
  final int serverPort;

  LowLatencySocketServer(this.serverIp, this.serverPort);

  Socket? _socket;
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  @override
  Future<void> connect(
    Function(Uint8List data) onData,
    Function(String?) onError,
    Function() onDone,
  ) async {
    final socket = await Socket.connect(serverIp, serverPort);
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;
    _buffer.clear();
    Logger.log(
      'Connected to: ${socket.remoteAddress.address}:${socket.remotePort}',
    );
    socket.listen(
      (chunk) => _handleChunk(chunk, onData),
      onDone: onDone,
      onError: (error, stackTrace) => onError(error.toString()),
    );
  }

  void _handleChunk(Uint8List chunk, Function(Uint8List data) onData) {
    _buffer.add(chunk);
    var bytes = _buffer.toBytes();
    int offset = 0;

    while (bytes.length - offset >= 4) {
      final header = ByteData.sublistView(bytes, offset, offset + 4);
      final packetLen = header.getUint32(0, Endian.big);
      if (packetLen < 0 || packetLen > 1024 * 1024) {
        _buffer.clear();
        return;
      }
      final totalLen = 4 + packetLen;
      if (bytes.length - offset < totalLen) {
        break;
      }
      // Copy frame so offsetInBytes == 0 (required by synergy_client_dart's data.buffer.asByteData()).
      onData(Uint8List.fromList(bytes.sublist(offset, offset + totalLen)));
      offset += totalLen;
    }

    if (offset > 0) {
      _buffer.clear();
      if (offset < bytes.length) {
        _buffer.add(Uint8List.sublistView(bytes, offset));
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _buffer.clear();
    _socket?.destroy();
    _socket = null;
  }

  @override
  Future<void> write(Uint8List data) async {
    _socket?.add(data);
  }
}
