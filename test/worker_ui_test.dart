import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:job_service_worker/job_service_worker.dart';

void main() {
  group('JobPlace.fromGeoJson', () {
    Map<String, dynamic> response(List<Map<String, dynamic>> features) => {'data': features};

    test('prefers the point that names the polygon', () {
      final place = JobPlace.fromGeoJson(
        response([
          {
            'id': 'room1',
            'building_ID': 'b1',
            'geometry': {
              'type': 'Polygon',
              'coordinates': [
                [
                  [77.0, 28.0],
                  [77.2, 28.0],
                  [77.2, 28.2],
                  [77.0, 28.2],
                ],
              ],
            },
            'properties': {'floor': 2},
          },
          {
            'id': 'pt1',
            'geometry': {'type': 'Point', 'coordinates': [77.1, 28.1]},
            'properties': {'polyId': 'room1', 'name': 'Radiology', 'floor': 2},
          },
        ]),
        'room1',
      )!;
      expect(place.name, 'Radiology');
      expect(place.location.latitude, 28.1);
      expect(place.location.longitude, 77.1);
      expect(place.floor, 2);
      expect(place.buildingId, 'b1');
      expect(place.floorLabel, 'Floor 2');
    });

    test('falls back to the polygon centre and its id', () {
      final place = JobPlace.fromGeoJson(
        response([
          {
            'id': 'room2',
            'geometry': {
              'type': 'Polygon',
              'coordinates': [
                [
                  [10.0, 20.0],
                  [12.0, 20.0],
                  [12.0, 22.0],
                  [10.0, 22.0],
                ],
              ],
            },
            'properties': {'floor': '0', 'building_ID': 'b2'},
          },
        ]),
        'room2',
      )!;
      expect(place.name, 'room2');
      expect(place.location.latitude, 21.0);
      expect(place.location.longitude, 11.0);
      expect(place.floorLabel, 'Ground floor');
      expect(place.buildingId, 'b2');
    });

    test('null when the id is not there', () {
      expect(JobPlace.fromGeoJson(response([]), 'x'), isNull);
      expect(JobPlace.fromGeoJson(null, 'x'), isNull);
    });
  });

  group('JobPerson', () {
    test('reads the populated requester and worker', () {
      final job = {
        'requestedBy': {'_id': 'r1', 'name': 'Requester 1', 'email': 'requester1@example.com', 'mobile': null},
        'assignedTo': {'_id': 'w1', 'name': 'Porter 1', 'email': 'porter1@example.com', 'mobile': 9876543210},
      };
      final r = JobPerson.requesterOf(job)!;
      expect(r.id, 'r1');
      expect(r.name, 'Requester 1');
      expect(r.mobile, isNull);
      expect(r.initials, 'R1');
      final w = JobPerson.workerOf(job)!;
      expect(w.mobile, '9876543210');
      expect(w.initials, 'P1');
    });

    test('a bare id, or nothing', () {
      expect(JobPerson.fromJson('abc')!.displayName, isNull);
      expect(JobPerson.fromJson('abc')!.initials, '?');
      expect(JobPerson.fromJson(null), isNull);
      expect(JobPerson.fromJson({'name': 'x'}), isNull);
      expect(JobPerson.fromJson({'_id': '1', 'email': 'asha.verma@x.com'})!.initials, 'AV');
    });
  });

  test('jobTypeLabel reads the job type', () {
    expect(jobTypeLabel({'jobType': 'WHEEL_CHAIR'}), 'Wheel Chair');
    expect(jobTypeLabel({}), 'Job');
  });

  test('WorkerReadiness describes each check', () {
    const r = WorkerReadiness(
      bluetooth: null,
      locationOn: true,
      locationGranted: true,
      locationAlways: false,
      alerts: true,
    );
    expect(r.describe(ReadinessCheck.bluetooth), 'Not needed');
    expect(r.describe(ReadinessCheck.location), 'Only while using the app');
    expect(r.ok(ReadinessCheck.bluetooth), isTrue);
    expect(r.ready, isFalse);
  });

  testWidgets('SlideToConfirm confirms only after a full slide', (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: SlideToConfirm(label: 'Slide to mark delivered', onConfirmed: () async => confirmed++),
          ),
        ),
      ),
    ));
    final knob = find.byIcon(Icons.arrow_forward_rounded);
    await tester.drag(knob, const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(confirmed, 0);
    await tester.drag(knob, const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });
}
