import ExpoModulesCore
import MapKit

final class PlaceMap: ExpoView, MKMapViewDelegate {
  let onPick = EventDispatcher()
  private let map = MKMapView()
  private let pin = MKPointAnnotation()

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    clipsToBounds = true
    map.delegate = self
    map.isPitchEnabled = false
    map.isRotateEnabled = false
    map.showsUserLocation = false
    map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 35.681236, longitude: 139.767125),
                                     latitudinalMeters: 3200, longitudinalMeters: 3200), animated: false)
    map.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(pick(_:))))
    addSubview(map)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    map.frame = bounds
    fitPathIfNeeded()
  }

  @objc private func pick(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    let point = map.convert(gesture.location(in: map), toCoordinateFrom: map)
    guard CLLocationCoordinate2DIsValid(point) else { return }
    onPick(["latitude": point.latitude, "longitude": point.longitude])
  }

  private var pendingRect: MKMapRect?
  private func fitPathIfNeeded() {
    guard let rect = pendingRect, bounds.width > 50, bounds.height > 65 else { return }
    pendingRect = nil
    map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 40, left: 25, bottom: 25, right: 25), animated: false)
  }

  private var path: [Waypoint] = []

  func updatePath(_ values: [[String: Double]]) {
    let points = values.compactMap { Waypoint($0) }
    guard path != points else { return }
    let appending = points.count == path.count + 1 && points.starts(with: path)
    path = points
    pendingRect = nil
    map.removeOverlays(map.overlays)
    guard points.count >= 2 else { return }
    let coords = points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    let line = MKPolyline(coordinates: coords, count: coords.count)
    map.addOverlay(line)
    if !appending || !map.visibleMapRect.contains(line.boundingMapRect) {
      pendingRect = line.boundingMapRect.insetBy(dx: -150, dy: -150)
      fitPathIfNeeded()
    }
  }

  func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
    let renderer = MKPolylineRenderer(overlay: overlay)
    renderer.strokeColor = .systemBlue
    renderer.lineWidth = 4
    return renderer
  }

  func updatePin(_ value: [String: Double]) {
    guard let lat = value["latitude"], let lon = value["longitude"] else {
      map.removeAnnotation(pin)
      return
    }
    let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    guard CLLocationCoordinate2DIsValid(point) else { return }
    pin.coordinate = point
    if !map.annotations.contains(where: { $0 === pin }) { map.addAnnotation(pin) }
    if value["focus"] == 2 {
      map.setCenter(point, animated: false)
    } else if value["focus"] == 1 {
      map.setRegion(MKCoordinateRegion(center: point, latitudinalMeters: 1400, longitudinalMeters: 1400),
                    animated: window != nil)
    }
  }
}
