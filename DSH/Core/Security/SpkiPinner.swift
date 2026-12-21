import CryptoKit
import Foundation

enum SpkiPinner {
    static func spkiDER(fromCertificateDER der: Data) throws -> Data {
        let bytes = [UInt8](der)
        let certificate = try DERReader.readTLV(bytes, at: 0)
        guard certificate.tag == 0x30 else {
            throw RpcError.invalidResponse("invalid certificate DER")
        }

        // Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm, signatureValue }
        let certificateChildren = try DERReader.children(of: certificate, in: bytes)
        guard let tbsCertificate = certificateChildren.first, tbsCertificate.tag == 0x30 else {
            throw RpcError.invalidResponse("invalid certificate DER")
        }

        // TBSCertificate ::= SEQUENCE { [0] version OPTIONAL, serialNumber, signature,
        //                               issuer, validity, subject, subjectPublicKeyInfo, ... }
        var tbsChildren = try DERReader.children(of: tbsCertificate, in: bytes)
        if let first = tbsChildren.first, first.tag == 0xA0 {
            tbsChildren.removeFirst()
        }
        guard tbsChildren.count > 5 else {
            throw RpcError.invalidResponse("invalid certificate DER")
        }

        let subjectPublicKeyInfo = tbsChildren[5]
        guard subjectPublicKeyInfo.tag == 0x30 else {
            throw RpcError.invalidResponse("invalid certificate DER")
        }
        return Data(bytes[subjectPublicKeyInfo.start..<subjectPublicKeyInfo.end])
    }

    static func fingerprint(ofSPKIDER spki: Data) -> String {
        Data(SHA256.hash(data: spki)).base64EncodedString()
    }

    static func fingerprint(ofCertificateDER der: Data) throws -> String {
        fingerprint(ofSPKIDER: try spkiDER(fromCertificateDER: der))
    }
}

enum PinDecision: Equatable, Sendable {
    case useDefault
    case acceptPinned
    case rejectMismatch
}

enum PinningPolicy {
    static func decision(expectedFingerprint: String?, leafCertificateDER: Data?) -> PinDecision {
        guard let expectedFingerprint else {
            return .useDefault
        }
        guard let leafCertificateDER,
              let actualFingerprint = try? SpkiPinner.fingerprint(ofCertificateDER: leafCertificateDER),
              actualFingerprint == expectedFingerprint else {
            return .rejectMismatch
        }
        return .acceptPinned
    }
}

private enum DERReader {
    struct TLV {
        let tag: UInt8
        let start: Int
        let contentStart: Int
        let end: Int
    }

    static func readTLV(_ bytes: [UInt8], at offset: Int) throws -> TLV {
        guard offset >= 0, offset + 2 <= bytes.count else {
            throw invalidDER
        }
        let tag = bytes[offset]
        // These structures never use high-tag-number form.
        guard tag & 0x1F != 0x1F else {
            throw invalidDER
        }

        var cursor = offset + 1
        let lengthByte = bytes[cursor]
        cursor += 1

        let length: Int
        if lengthByte & 0x80 == 0 {
            length = Int(lengthByte)
        } else {
            let lengthByteCount = Int(lengthByte & 0x7F)
            // Indefinite length (0) and overlong lengths are invalid DER.
            guard lengthByteCount >= 1, lengthByteCount <= 4, cursor + lengthByteCount <= bytes.count else {
                throw invalidDER
            }
            guard bytes[cursor] != 0 else {
                throw invalidDER
            }
            var value = 0
            for _ in 0..<lengthByteCount {
                value = (value << 8) | Int(bytes[cursor])
                cursor += 1
            }
            length = value
        }

        let contentStart = cursor
        guard contentStart <= bytes.count, length <= bytes.count - contentStart else {
            throw invalidDER
        }
        return TLV(tag: tag, start: offset, contentStart: contentStart, end: contentStart + length)
    }

    static func children(of parent: TLV, in bytes: [UInt8]) throws -> [TLV] {
        guard parent.tag & 0x20 != 0 else {
            throw invalidDER
        }
        var result: [TLV] = []
        var cursor = parent.contentStart
        while cursor < parent.end {
            let child = try readTLV(bytes, at: cursor)
            guard child.end <= parent.end else {
                throw invalidDER
            }
            result.append(child)
            cursor = child.end
        }
        return result
    }

    private static var invalidDER: RpcError {
        .invalidResponse("invalid certificate DER")
    }
}
