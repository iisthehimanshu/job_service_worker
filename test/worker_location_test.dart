import 'package:flutter_test/flutter_test.dart';
import 'package:job_service_worker/src/worker_location.dart';

void main() {
  test('beacon fix wins and carries building and floor', () {
    final l = WorkerLocation.fromEngine({
      'beaconLocation': {'latitude': 28.5, 'longitude': 77.1, 'floor': 2, 'bid': 'b1'},
      'gpsLocation': {'latitude': 1.0, 'longitude': 2.0},
    })!;
    expect([l.latitude, l.longitude, l.floor, l.buildingId, l.indoor], [28.5, 77.1, 2, 'b1', true]);
    final back = WorkerLocation.fromJson(l.toJson());
    expect([back.latitude, back.longitude, back.floor, back.buildingId], [28.5, 77.1, 2, 'b1']);
  });

  test('GPS fix: floor 0, no building', () {
    final l = WorkerLocation.fromEngine({'gpsLocation': {'latitude': 1, 'longitude': 2}})!;
    expect([l.latitude, l.longitude, l.floor, l.buildingId, l.indoor], [1.0, 2.0, 0, null, false]);
  });

  test('no fix: null', () {
    expect(WorkerLocation.fromEngine({'beaconLocation': null, 'gpsLocation': null}), isNull);
  });
}
