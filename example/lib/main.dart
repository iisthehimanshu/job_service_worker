import 'package:flutter/material.dart';
import 'package:job_service_worker/job_service_worker.dart';

// The servers, with the keys localization_engine uses for them. Tokens
// are per server: sign out and in again after switching.
// ignore: unused_element
const _dev = DataConfig(
  baseUrl: 'https://dev.iwayplus.in',
  apiKey: '7cc62870-d67e-11f0-91ed-2f0eb903e7db',
);
const _maps = DataConfig(
  baseUrl: 'https://maps.iwayplus.in',
  apiKey: '63a0a740-cc23-11f0-b58c-17043284b6b2',
);

Future<void> main() async {
  await JobServiceWorker.init(_maps);
  runApp(const MaterialApp(
    title: 'Job Worker',
    home: JobWorkerScreen(
      defaultVenueName: 'DEPwd',
      appId: 'com.iwayplus.navigation',
    ),
  ));
}
