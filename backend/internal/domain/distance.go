package domain

import "math"

type Coordinates struct {
	Lat float64
	Lng float64
}

func Position(lat, lng *float64) *Coordinates {
	if lat == nil || lng == nil || math.IsNaN(*lat) || math.IsNaN(*lng) ||
		*lat < -90 || *lat > 90 || *lng < -180 || *lng > 180 {
		return nil
	}
	return &Coordinates{Lat: *lat, Lng: *lng}
}

func DistanceKm(a, b Coordinates) float64 {
	const radians = math.Pi / 180
	sinLat := math.Sin((b.Lat - a.Lat) * radians / 2)
	sinLng := math.Sin((b.Lng - a.Lng) * radians / 2)
	h := sinLat*sinLat + math.Cos(a.Lat*radians)*math.Cos(b.Lat*radians)*sinLng*sinLng
	return 6371 * 2 * math.Asin(math.Sqrt(min(1, h)))
}
