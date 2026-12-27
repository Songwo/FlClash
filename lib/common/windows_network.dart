import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'network_guard.dart';

/// The fixed prefix of IP_ADAPTER_ADDRESSES_LH, through Ipv6IfIndex.
final class _Adapter extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int index;
  external Pointer<_Adapter> next;
  external Pointer<Void> id;
  external Pointer<Void> unicast;
  external Pointer<Void> anycast;
  external Pointer<Void> multicast;
  external Pointer<_Server> servers;
  external Pointer<Utf16> suffix;
  external Pointer<Utf16> description;
  external Pointer<Utf16> name;
  @Array(8)
  external Array<Uint8> mac;
  @Uint32()
  external int macLength;
  @Uint32()
  external int flags;
  @Uint32()
  external int mtu;
  @Uint32()
  external int kind;
  @Uint32()
  external int status;
  @Uint32()
  external int ipv6Index;
}

final class _Server extends Struct {
  @Uint64()
  external int header;
  external Pointer<_Server> next;
  external Pointer<Uint8> address;
  @Int32()
  external int length;
}

/// IP Helper aligns the first MIB_IPFORWARD_ROW2 to its 64-bit LUID.
final class _Table extends Struct {
  @Uint32()
  external int count;
  @Array(1)
  external Array<_Row> rows;
}

final class _Row extends Struct {
  @Uint64()
  external int luid;
  @Uint32()
  external int index;
  @Array(28)
  external Array<Uint8> destination;
  @Uint8()
  external int prefix;
  @Array(3)
  external Array<Uint8> padding;
  @Array(28)
  external Array<Uint8> nextHop;
  @Uint8()
  external int sitePrefix;
  @Uint32()
  external int valid;
  @Uint32()
  external int preferred;
  @Uint32()
  external int metric;
  @Uint32()
  external int protocol;
  @Uint32()
  external int flags;
  @Uint32()
  external int age;
  @Uint32()
  external int origin;
}

typedef _AdaptersNative =
    Uint32 Function(
      Uint32,
      Uint32,
      Pointer<Void>,
      Pointer<_Adapter>,
      Pointer<Uint32>,
    );
typedef _AdaptersDart =
    int Function(int, int, Pointer<Void>, Pointer<_Adapter>, Pointer<Uint32>);

String? _address(int family, int length, int Function(int) byte) {
  final v4 = family == 2;
  if (!v4 && family != 23) return null;
  final offset = v4 ? 4 : 8;
  final count = v4 ? 4 : 16;
  if (length < offset + count) throw const FormatException();
  return InternetAddress.fromRawAddress(
    Uint8List.fromList(List.generate(count, (i) => byte(offset + i))),
  ).address;
}

List<String> _servers(Pointer<_Server> pointer) {
  final servers = <String>[];
  while (pointer != nullptr) {
    final entry = pointer.ref;
    if (entry.address != nullptr && entry.length >= 2) {
      final ip = _address(
        entry.address.cast<Uint16>().value,
        entry.length,
        (i) => entry.address[i],
      );
      if (ip != null) servers.add(ip);
    }
    pointer = entry.next;
  }
  return servers;
}

Map<int, List<String>> _routes(DynamicLibrary lib, Arena arena) {
  final get = lib
      .lookupFunction<
        Uint32 Function(Uint16, Pointer<Pointer<_Table>>),
        int Function(int, Pointer<Pointer<_Table>>)
      >('GetIpForwardTable2');
  final free = lib
      .lookupFunction<
        Void Function(Pointer<_Table>),
        void Function(Pointer<_Table>)
      >('FreeMibTable');
  final output = arena<Pointer<_Table>>();
  if (get(0, output) != 0 || output.value == nullptr) {
    throw const FormatException();
  }
  final table = output.value;
  try {
    final result = <int, List<String>>{};
    final start = (table.cast<Uint8>() + (sizeOf<_Table>() - sizeOf<_Row>()))
        .cast<_Row>();
    for (var i = 0; i < table.ref.count; i++) {
      final row = start[i];
      if (row.valid == 0) continue;
      final ip = _address(row.destination[0], 28, (j) => row.destination[j]);
      if (ip != null) {
        (result[row.index] ??= []).add('$ip/${row.prefix}');
      }
    }
    return result;
  } finally {
    free(table);
  }
}

String _read(Pointer<Utf16> value) =>
    value == nullptr ? '' : value.toDartString();

List<NetworkLink> _links(Arena arena) {
  final lib = DynamicLibrary.open(
    '${Platform.environment['SystemRoot']}\\System32\\iphlpapi.dll',
  );
  try {
    return _readAdapters(lib, arena);
  } finally {
    lib.close();
  }
}

List<NetworkLink> _readAdapters(DynamicLibrary lib, Arena arena) {
  final get = lib.lookupFunction<_AdaptersNative, _AdaptersDart>(
    'GetAdaptersAddresses',
  );
  final size = arena<Uint32>()..value = 16 * 1024;
  for (var attempt = 0; attempt < 3; attempt++) {
    if (size.value > 16 * 1024 * 1024) throw const FormatException();
    var item = arena<Uint8>(size.value).cast<_Adapter>();
    final code = get(0, 0x106, nullptr, item, size);
    if (code == 111) continue;
    if (code != 0) throw const FormatException();
    final routes = _routes(lib, arena);
    final links = <NetworkLink>[];
    while (item != nullptr) {
      final adapter = item.ref;
      if (adapter.length < sizeOf<_Adapter>()) throw const FormatException();
      item = adapter.next;
      if (adapter.status != 1 || adapter.kind == 24) continue;
      links.add(
        NetworkLink(
          name: _read(adapter.name),
          description: _read(adapter.description),
          kind: adapter.kind,
          suffix: _read(adapter.suffix),
          dns: _servers(adapter.servers),
          routes: [
            ...?routes[adapter.index],
            if (adapter.ipv6Index != adapter.index)
              ...?routes[adapter.ipv6Index],
          ],
        ),
      );
    }
    return links;
  }
  throw const FormatException();
}

Future<NetworkGuard> inspectWindowsNetwork(String device) async {
  if (!Platform.isWindows) return const NetworkGuard.unavailable();
  try {
    return await Isolate.run(
      () => NetworkGuard.inspect(using(_links), device: device),
    );
  } catch (_) {
    return const NetworkGuard.unavailable();
  }
}
