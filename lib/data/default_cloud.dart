import 'cloud_store.dart';

// Supplied by the build environment. Never commit actual project parameters.
const defaultCloud = CloudConfig(
  String.fromEnvironment('PINGR_SUPABASE_URL'),
  String.fromEnvironment('PINGR_SUPABASE_PUBLIC_KEY'),
);
