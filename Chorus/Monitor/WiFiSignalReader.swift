import ChorusCore
import CoreWLAN
import Foundation

struct WiFiSignalReader: Sendable {
    func read() -> WiFiSignal? {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        // Do not read network name or hardware address — those need location permission.
        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        let channel = interface.wlanChannel()
        let txRate = interface.transmitRate()

        let rssiValue: Int? = rssi == 0 ? nil : Int(rssi)
        let noiseValue: Int? = noise == 0 ? nil : Int(noise)
        let channelNumber: Int? = channel.map { Int($0.channelNumber) }
        let band: String? = {
            guard let channel else { return nil }
            switch channel.channelBand {
            case .band2GHz: return "2.4 GHz"
            case .band5GHz: return "5 GHz"
            case .band6GHz: return "6 GHz"
            default: return nil
            }
        }()
        let txRateMbps: Double? = txRate > 0 ? txRate : nil

        if rssiValue == nil, noiseValue == nil, channelNumber == nil, txRateMbps == nil {
            return nil
        }
        return WiFiSignal(
            rssi: rssiValue,
            noise: noiseValue,
            channel: channelNumber,
            band: band,
            txRateMbps: txRateMbps
        )
    }
}
