/// What is on a scooter's license plate: three characters above three.
typedef LicensePlate = ({String top, String bottom});

/// Stands in for the real plate of the scooter with the Bluetooth id [scooterId].
LicensePlate placeholderPlate(String scooterId, {required bool librescoot}) {
  if (librescoot) return (top: 'LBR', bottom: 'SCT');
  final checksum = scooterId.codeUnits.fold(0, (sum, unit) => sum + unit);
  return checksum.isEven ? (top: 'STA', bottom: 'SIS') : (top: 'SCT', bottom: 'ROS');
}
