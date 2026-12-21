import Foundation
import CryptoKit

public enum Backup {
    public static let maximumBytes = 512 * 1_048_576
    private static let header = Data("CheckIn-1\n".utf8)

    public static func create(_ garage: GarageData) throws -> (data: Data, key: String) {
        try garage.validate()
        let key = SymmetricKey(size: .bits256)
        let sealed = try AES.GCM.seal(JSONEncoder().encode(garage), using: key, authenticating: header)
        guard let combined = sealed.combined else { throw GarageError("Could not save archive.") }
        guard header.count + combined.count <= maximumBytes else { throw GarageError("Archive exceeds 512 MB.") }
        return (header + combined, key.withUnsafeBytes { Data($0).base64EncodedString() })
    }

    public static func open(_ file: Data, key: String) throws -> GarageData {
        guard file.starts(with: header), let raw = Data(base64Encoded: key.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw.count == 32 else { throw GarageError("Check the archive and recovery key.") }
        let box = try AES.GCM.SealedBox(combined: file.dropFirst(header.count))
        let decoded = try AES.GCM.open(box, using: SymmetricKey(data: raw), authenticating: header)
        let garage = try JSONDecoder().decode(GarageData.self, from: decoded)
        try garage.validate()
        return garage
    }
}
