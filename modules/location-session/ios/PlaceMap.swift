import ExpoModulesCore
import MapKit

final class PlaceMap: ExpoView {
  let onPick = EventDispatcher()
  private let map = MKMapView()
  private let pin = MKPointAnnotation()

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    clipsToBounds = true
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
  }

  @objc private func pick(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    let point = map.convert(gesture.location(in: map), toCoordinateFrom: map)
    guard CLLocationCoordinate2DIsValid(point) else { return }
    onPick(["latitude": point.latitude, "longitude": point.longitude])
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
    if value["focus"] == 1 {
      map.setRegion(MKCoordinateRegion(center: point, latitudinalMeters: 1400, longitudinalMeters: 1400),
                    animated: window != nil)
    }
  }
}
