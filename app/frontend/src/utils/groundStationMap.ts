import { wgs84ToGcj02 } from './mapCoordinates'

export function geographicPosition(latitude: unknown, longitude: unknown): [number, number] | null {
  if (typeof latitude !== 'number' || typeof longitude !== 'number'
    || !Number.isFinite(latitude) || !Number.isFinite(longitude)
    || Math.abs(latitude) > 85.05112878 || Math.abs(longitude) > 180
    || (latitude === 0 && longitude === 0)) return null
  const point = wgs84ToGcj02(latitude, longitude)
  return [point.latitude, point.longitude]
}
