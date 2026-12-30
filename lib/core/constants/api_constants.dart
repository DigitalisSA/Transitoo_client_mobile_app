// lib/core/constants/api_constants.dart
class ApiConstants {
  ApiConstants._();

  // ── App updates & access control (TNOT) ──
  static const String appVersionEndpoint = '$notiBaseUrl/api/app/version';
  static const String deviceRegisterEndpoint = '$notiBaseUrl/api/app/devices/register';
  static const String accessCheckEndpoint = '$notiBaseUrl/api/app/access';

  // ── Client Service (TCS) ──
  static const String baseUrl = 'https://tcs.digitalissa.com/api/v1';
  static const String wsUrl = 'https://tcs.digitalissa.com';

  // ── Orders Service (TOS) ──
  static const String ordersEndpoint = 'https://tos.digitalissa.com/api/orders';

  // ── Driver Service (TDS) ──
  static const String tdsBaseUrl = 'https://tds.digitalissa.com';

  // ── IAM Service (TIAM) ──
  static const String tiamBaseUrl = 'https://tiam.digitalissa.com';

  // ── Notification Service (TNOT) ──
  static const String notiBaseUrl = 'https://tnot.digitalissa.com';
  static const String notiWsUrl = 'https://tnot.digitalissa.com';

  // ── Rental / Vehicle Service (TVS) ──
  static const String tvsBaseUrl = 'https://tvs.digitalissa.com';
  static const String tvsVehiculesBase = '$tvsBaseUrl/api/vehicules';

  // TVS – collections
  static const String rentalAvailableVehiclesEndpoint =
      '$tvsVehiculesBase/locations/vehicules-disponibles';
  static const String rentalCategoriesEndpoint =
      '$tvsVehiculesBase/vehicule-categories-intelligent';

  // TVS – static assets
  static const String rentalVehiclePhotosEndpoint = '$tvsVehiculesBase/photos';
  static const String rentalCategoryIconsEndpoint =
      '$tvsVehiculesBase/vehicule-categories/icons';

  // TVS – per-vehicle (parameterised)
  static String rentalVehicleEndpoint(int vehicleId) =>
      '$tvsVehiculesBase/$vehicleId';
  static String rentalVehicleDisponibiliteEndpoint(int vehicleId) =>
      '$tvsVehiculesBase/$vehicleId/disponibilite';

  // TVS – devis & contrats (location flow)
  static const String rentalDevisEndpoint = '$tvsVehiculesBase/locations/devis';
  static const String rentalContractsEndpoint = '$tvsVehiculesBase/locations';
  static String rentalContractEndpoint(String locationId) =>
      '$tvsVehiculesBase/locations/$locationId';
  static String rentalContractCancelEndpoint(String locationId) =>
      '$tvsVehiculesBase/locations/$locationId/annuler';

  // Auth endpoints (TCS)
  static const String sendOtpEndpoint = '$baseUrl/auth/send-otp';
  static const String resendOtpEndpoint = '$baseUrl/auth/resend-otp';
  static const String verifyOtpEndpoint = '$baseUrl/auth/verify-otp';
  static const String refreshEndpoint = '$baseUrl/auth/refresh';
  static const String logoutEndpoint = '$baseUrl/auth/logout';
  static const String meEndpoint = '$baseUrl/auth/me';
  static const String updateProfileEndpoint = '$baseUrl/clients/profile';
  static const String revokeAllEndpoint = '$baseUrl/auth/revoke-all';

  static const Duration requestTimeout = Duration(seconds: 30);
  static const Duration quickRequestTimeout = Duration(seconds: 15);
}