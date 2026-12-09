import CryptoKit
import Foundation
import Security

enum ChatGPTIdentity {
    struct Claims: Decodable {
        let iss: String
        let sub: String
        let exp: Double
        let iat: Double
        let aud: [String]
        let nonce: String?
        let email: String?
        let azp: String?

        enum CodingKeys: String, CodingKey { case iss, sub, exp, iat, aud, nonce, email, azp }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            iss = try values.decode(String.self, forKey: .iss)
            sub = try values.decode(String.self, forKey: .sub)
            exp = try values.decode(Double.self, forKey: .exp)
            iat = try values.decode(Double.self, forKey: .iat)
            nonce = try values.decodeIfPresent(String.self, forKey: .nonce)
            email = try values.decodeIfPresent(String.self, forKey: .email)
            azp = try values.decodeIfPresent(String.self, forKey: .azp)
            if let audience = try? values.decode(String.self, forKey: .aud) { aud = [audience] }
            else { aud = try values.decode([String].self, forKey: .aud) }
        }
    }

    private struct Header: Decodable { let alg: String; let kid: String }
    private struct KeySet: Decodable { let keys: [Key] }
    private struct Key: Decodable {
        let kid: String
        let kty: String
        let n: String?
        let e: String?
        let alg: String?
        let use: String?
    }

    static func validate(_ token: String, clientID: String, nonce: String?, keys: Data) throws -> Claims {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let decoder = JSONDecoder()
        guard parts.count == 3, token.count <= 32_768,
              let headerBytes = decodeBase64URL(parts[0]), let payload = decodeBase64URL(parts[1]),
              let signature = decodeBase64URL(parts[2]),
              let header = try? decoder.decode(Header.self, from: headerBytes), header.alg == "RS256",
              let keySet = try? decoder.decode(KeySet.self, from: keys),
              let key = keySet.keys.first(where: { $0.kid == header.kid && $0.kty == "RSA" }),
              key.alg == nil || key.alg == "RS256", key.use == nil || key.use == "sig",
              let modulus = key.n.flatMap(decodeBase64URL), (256...1024).contains(modulus.count),
              let exponent = key.e.flatMap(decodeBase64URL), (1...8).contains(exponent.count) else {
            throw ChatGPTPlanError.identity
        }

        let der = encodeDER(0x30, derInteger(modulus) + derInteger(exponent))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                          kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let publicKey = SecKeyCreateWithData(der as CFData, attributes, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil),
              let claims = try? decoder.decode(Claims.self, from: payload) else {
            throw ChatGPTPlanError.identity
        }
        let now = Date().timeIntervalSince1970
        guard claims.iss == "https://auth.openai.com", !claims.sub.isEmpty,
              claims.aud.contains(clientID), claims.aud.count == 1 || claims.azp == clientID,
              claims.azp == nil || claims.azp == clientID,
              claims.exp > now - 5, claims.iat <= now + 5,
              nonce == nil || claims.nonce == nonce else { throw ChatGPTPlanError.identity }
        return claims
    }

    static func randomValue() throws -> String {
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw ChatGPTPlanError.identity }
        return encodeBase64URL(bytes)
    }

    static func challenge(_ verifier: String) -> String {
        encodeBase64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func encodeBase64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func decodeBase64URL(_ value: String) -> Data? {
        var text = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text)
    }

    private static func encodeDER(_ tag: UInt8, _ data: Data) -> Data {
        let size = data.count
        if size < 128 { return Data([tag, UInt8(size)]) + data }
        if size < 256 { return Data([tag, 0x81, UInt8(size)]) + data }
        return Data([tag, 0x82, UInt8(size >> 8), UInt8(size & 0xff)]) + data
    }

    private static func derInteger(_ value: Data) -> Data {
        let trimmed = value.drop(while: { $0 == 0 })
        let padded = trimmed.first.map { $0 >= 0x80 } ?? false
        let body = trimmed.isEmpty ? Data([0]) : (padded ? Data([0]) + trimmed : Data(trimmed))
        return encodeDER(0x02, body)
    }
}
