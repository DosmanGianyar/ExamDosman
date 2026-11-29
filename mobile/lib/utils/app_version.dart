const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.9.5',
);
const int kBuildNumber = int.fromEnvironment(
  'APP_BUILD_NUMBER',
  defaultValue: 166,
);
const String kAppVersionFull = 'EXAM DOSMAN v$kAppVersion';
