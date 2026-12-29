import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'logic.dart' show isMapsLinkHost;
import 'models.dart';

/// DailyLah API (Render). Override at build time:
/// flutter run --dart-define=API_URL=http://10.0.2.2:8000
const apiUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'https://dailylah-api.onrender.com',
);

/// Static site (Vercel) that serves /data/manifest.json and the data bundles.
/// Override with --dart-define=WEB_URL=... to use a single base URL.
const webUrlOverride = String.fromEnvironment('WEB_URL');

/// Tried in order: dailylah.sg, then the tursinalabs.com subdomain, then the Vercel
/// URL in case DNS for a custom domain breaks (or the .sg renewal lapses).
/// All three serve the same deployment.
const webUrls = <String>[
  'https://dailylah.sg',
  'https://dailylah.tursinalabs.com',
  'https://dailylah-web.vercel.app',
];

class DailyLahApi {
  DailyLahApi([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: apiUrl,
              // Render free instances can take a while to wake up.
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final Dio _dio;

  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? query]) async =>
      (await _dio.get<Map<String, dynamic>>(path, queryParameters: query)).data!;

  Future<Map<String, dynamic>> forecast() => _get('/v1/weather/forecast');

  Future<Map<String, dynamic>> weather(String kind) => _get('/v1/weather/$kind');

  Future<Map<String, dynamic>> trainAlerts() => _get('/v1/train-alerts');

  Future<Map<String, dynamic>> busArrival(String stopCode) => _get('/v1/bus-arrival/$stopCode');

  /// Live EV charger status at one car park's postal code (6 digits).
  Future<Map<String, dynamic>> ev(String postal) => _get('/v1/ev/$postal');

  Future<Map<String, dynamic>> crowd(String line, {String kind = 'realtime'}) =>
      _get('/v1/crowd/$line', {'kind': kind});

  /// Lifts under maintenance at every MRT station: {"data": [{"c", "n", "id", "d"}]}.
  Future<Map<String, dynamic>> lifts() => _get('/v1/lifts');

  /// Live availability for all HDB car parks: {"data": {"ACB": [total, available]}}.
  Future<Map<String, dynamic>> carparks() => _get('/v1/carpark');

  /// Available taxi positions, rounded: {"data": [[lat, lng], ...]}.
  Future<Map<String, dynamic>> taxis() => _get('/v1/taxi');

  /// Live lots for LTA/URA/HDB car parks, cars (C) and motorcycles (Y).
  Future<Map<String, dynamic>> parking() => _get('/v1/parking');

  /// Current traffic incidents.
  Future<Map<String, dynamic>> trafficIncidents() => _get('/v1/traffic-incidents');

  /// LTA details for one mode of a planned trip near a point of the trip (never the phone's own
  /// position, see `tripExtrasProvider`): [mode] is bicycle, car, motorcycle or taxi.
  Future<Map<String, dynamic>> tripExtras(String mode, double lat, double lng) =>
      _get('/v1/trip-extras', {'mode': mode, 'lat': lat, 'lng': lng});

  /// The walking route from a bus stop or station exit to a planned place (never from the phone's own
  /// position): {"data": {"metres", "line", "steps": [{"t", "r", "m", "la", "lo"}]}}, data null without one.
  Future<Map<String, dynamic>> walk(double fromLat, double fromLng, double toLat, double toLng) =>
      _get('/v1/walk', {'from_lat': fromLat, 'from_lng': fromLng, 'to_lat': toLat, 'to_lng': toLng});

  /// CEA register lookup by registration number.
  Future<Map<String, dynamic>> agent(String regNo) => _get('/v1/agent/${Uri.encodeComponent(regNo)}');
}

/// Address search on OneMap (Singapore Land Authority), through our API, which adds the
/// OneMap token. Only the text the user types is sent; used to set Home/Work/School and
/// to look up a postal code. Falls back to OneMap directly if our server does not answer.
class OneMapApi {
  OneMapApi([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final Dio _dio;

  Future<Map<String, dynamic>> search(String query) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('$apiUrl/v1/search', queryParameters: {'q': query});
      final data = res.data?['data'];
      if (data is Map<String, dynamic>) return data;
    } on DioException {
      // Server asleep or down: try OneMap directly below.
    }
    return (await _dio.get<Map<String, dynamic>>(
      'https://www.onemap.gov.sg/api/common/elastic/search',
      queryParameters: {'searchVal': query, 'returnGeom': 'Y', 'getAddrDetails': 'Y', 'pageNum': 1},
    ))
        .data!;
  }
}

/// Place names (shops, restaurants, malls) for Plan a trip, through our API, which holds the
/// Geoapify key: it never ships in the app, so there is no direct fallback. Only the typed text
/// is sent. A failure throws; [placeSearchProvider] then searches OneMap instead.
class PlacesApi {
  PlacesApi([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final Dio _dio;

  /// The whole answer, {"fetched_at": ..., "data": [{name, address, postal, lat, lng, type}]}.
  Future<Map<String, dynamic>> search(String query) async =>
      (await _dio.get<Map<String, dynamic>>('$apiUrl/v1/places', queryParameters: {'q': query})).data!;
}

/// Static data bundles listed in /data/manifest.json. Each file is cached on the
/// device and downloaded again only when its sha256 in the manifest changes.
/// Tries each base URL in [webUrls] until one answers.
class BundleRepository {
  BundleRepository({Dio? dio, List<String>? baseUrls, Future<Directory> Function()? storageDir})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 60),
            )),
        _baseUrls = baseUrls ?? (webUrlOverride.isNotEmpty ? [webUrlOverride] : webUrls),
        _storageDir = storageDir ?? getApplicationSupportDirectory;

  final Dio _dio;
  final List<String> _baseUrls;
  final Future<Directory> Function() _storageDir;
  Future<(String, Map<String, dynamic>)?>? _manifestFuture;
  final _memory = <String, Object?>{};
  final _loading = <String, Future<Object?>>{};

  Future<File> _file(String name) async => File('${(await _storageDir()).path}/$name');

  /// The manifest and the base URL that served it, or null when every host failed.
  Future<(String, Map<String, dynamic>)?> manifest() => _manifestFuture ??= _fetchManifest();

  Future<(String, Map<String, dynamic>)?> _fetchManifest() async {
    for (final base in _baseUrls) {
      try {
        final res = await _dio.get<Map<String, dynamic>>('$base/data/manifest.json');
        if (res.data != null) return (base, res.data!);
      } on DioException {
        continue; // try the next base URL
      }
    }
    _manifestFuture = null; // allow a retry later in this session
    return null;
  }

  /// Version string for one bundle: its sha256 from the manifest, or the manifest
  /// version for older manifests without per-file entries.
  static String? versionOf(Map<String, dynamic> manifest, String name) {
    final files = manifest['files'];
    if (files is Map && files[name] is Map) return '${(files[name] as Map)['sha256']}';
    return manifest['version'] as String?;
  }

  /// Decoded JSON of `/data/<name>.json`, or null when never downloaded and offline.
  ///
  /// Several parts of the app ask for the same bundle at start, so one load per name runs
  /// at a time and the others wait for it. A download is saved only when it is valid JSON,
  /// through a temp file and a rename, so a cut-off download never replaces a good copy.
  /// A saved copy that does not decode is deleted and downloaded again.
  Future<Object?> load(String name) {
    if (_memory.containsKey(name)) return Future.value(_memory[name]);
    // The block body matters: `=> _loading.remove(name)` would return this same future to
    // whenComplete, which then waits for itself forever.
    return _loading[name] ??= _load(name).whenComplete(() {
      _loading.remove(name);
    });
  }

  Future<Object?> _load(String name, {bool retried = false}) async {
    final cached = await _file('$name.json');
    final versionFile = await _file('$name.version');
    String? localVersion;
    if (await versionFile.exists()) localVersion = await versionFile.readAsString();

    try {
      final found = await manifest();
      if (found != null) {
        final (base, m) = found;
        final remoteVersion = versionOf(m, name);
        if (remoteVersion != null && (remoteVersion != localVersion || !await cached.exists())) {
          final res = await _dio.get<String>(
            '$base/data/$name.json',
            options: Options(responseType: ResponseType.plain),
          );
          final body = res.data;
          final value = body == null ? null : _decode(body);
          if (value != null) {
            // Unique name: the background task may save the same bundle at the same time.
            final tmp = await _file('$name.json.${DateTime.now().microsecondsSinceEpoch}.tmp');
            await tmp.writeAsString(body!, flush: true);
            await tmp.rename(cached.path);
            await versionFile.writeAsString(remoteVersion, flush: true);
            _memory[name] = value;
            return value;
          }
          // Cut off or not JSON: keep the copy we have and try again next time.
        }
      }
    } on DioException {
      // Offline or every host down: fall back to the cached copy below.
    } on FileSystemException {
      // Could not save: fall back to the cached copy below.
    }

    if (!await cached.exists()) return null;
    final value = _decode(await cached.readAsString());
    if (value == null) {
      // A broken copy from an older version or an interrupted write: drop it.
      await _delete(cached);
      await _delete(versionFile);
      return retried ? null : _load(name, retried: true);
    }
    _memory[name] = value;
    return value;
  }

  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static Future<void> _delete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// Forget the manifest and in-memory copies so the next load checks for new data
  /// (called when the app comes back to the foreground).
  void refresh() {
    _manifestFuture = null;
    _memory.clear();
  }

  /// True when the bundle changed since [knownVersion] (used to spot new HDB data).
  Future<String?> remoteVersion(String name) async {
    final found = await manifest();
    return found == null ? null : versionOf(found.$2, name);
  }
}

/// Offline bus stop list, on top of [BundleRepository].
class BusStopRepository {
  BusStopRepository({Dio? dio, List<String>? baseUrls, Future<Directory> Function()? storageDir})
      : _bundles = BundleRepository(dio: dio, baseUrls: baseUrls, storageDir: storageDir);

  BusStopRepository.fromBundles(this._bundles);

  final BundleRepository _bundles;
  List<BusStop>? _memory;

  Future<List<BusStop>> load() async {
    if (_memory != null) return _memory!;
    final rows = await _bundles.load('bus_stops');
    if (rows is! List) return const [];
    _memory = [for (final r in rows) BusStop.fromBundle(r as Map<String, dynamic>)];
    return _memory!;
  }
}

/// Opens a short Google Maps link (maps.app.goo.gl/...) shared to DailyLah and returns the full
/// Google Maps address it leads to, where the destination's name, address and pin are. Follows
/// redirects by hand and only while they stay on Google Maps hosts; nothing is sent but the link.
class MapsLinks {
  MapsLinks([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
              followRedirects: false,
              validateStatus: (code) => code != null && code < 500,
              headers: {'User-Agent': 'DailyLah'},
            ));

  final Dio _dio;

  Future<String?> expand(String link) async {
    var uri = Uri.tryParse(link);
    String? last;
    // Only short links are opened; the full Google Maps address they lead to is read, not loaded.
    bool short(Uri u) => const {'maps.app.goo.gl', 'goo.gl', 'g.co', 'share.google'}.contains(u.host.toLowerCase());
    for (var hop = 0; hop < 5 && uri != null && isMapsLinkHost(uri) && short(uri); hop++) {
      last = uri.toString();
      final res = await _dio.getUri<String>(uri, options: Options(responseType: ResponseType.plain));
      final to = res.headers.value('location');
      if (to == null || res.statusCode == null || res.statusCode! < 300 || res.statusCode! >= 400) break;
      uri = uri.resolve(to);
    }
    if (uri != null && isMapsLinkHost(uri)) last = uri.toString();
    return last;
  }
}
