//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

struct FLOEMediaIntegrationTests {
    @Test("A FLOE media source with omitted hashes parses through FFI and roundtrips without fabricating hashes")
    func floeOmittedHashes() throws {
        let mxcURL = "mxc://notareal.hs/floe-ffi-omitted-hashes"
        let inputJSON = try makeEncryptedSourceJSON(url: mxcURL,
                                                    version: "com.beeper.floe.v1",
                                                    extraFields: [
                                                        "floe_key": Self.syntheticFLOEKey,
                                                        "floe_header": Self.syntheticFLOEHeader,
                                                        "com.example.extra": "preserved"
                                                    ])
        
        let mediaSource = try MediaSource.fromJson(json: inputJSON)
        let proxy = MediaSourceProxy(source: mediaSource, mimeType: "image/jpeg")
        
        #expect(mediaSource.url() == mxcURL)
        #expect(proxy.url?.absoluteString == mxcURL)
        
        let roundtrippedJSON = mediaSource.toJson()
        let file = try decodeEncryptedFileObject(from: roundtrippedJSON)
        #expect(file["url"] as? String == mxcURL)
        #expect(file["v"] as? String == "com.beeper.floe.v1")
        #expect(file["floe_key"] as? String == Self.syntheticFLOEKey)
        #expect(file["floe_header"] as? String == Self.syntheticFLOEHeader)
        #expect(file["com.example.extra"] as? String == "preserved")
        #expect(file["hashes"] == nil)
        
        let reparsed = try MediaSource.fromJson(json: roundtrippedJSON)
        #expect(reparsed.url() == mxcURL)
    }
    
    @Test("A FLOE media source with a valid SHA-256 hash preserves the hash across FFI roundtrips")
    func floeWithSHA256() throws {
        let mxcURL = "mxc://notareal.hs/floe-ffi-with-hash"
        let inputJSON = try makeEncryptedSourceJSON(url: mxcURL,
                                                    version: "com.beeper.floe.v1",
                                                    extraFields: [
                                                        "floe_key": Self.syntheticFLOEKey,
                                                        "floe_header": Self.syntheticFLOEHeader,
                                                        "hashes": ["sha256": Self.syntheticSHA256]
                                                    ])
        
        let mediaSource = try MediaSource.fromJson(json: inputJSON)
        #expect(mediaSource.url() == mxcURL)
        
        let file = try decodeEncryptedFileObject(from: mediaSource.toJson())
        let hashes = try #require(file["hashes"] as? [String: String])
        #expect(hashes["sha256"] == Self.syntheticSHA256)
        #expect(file["floe_key"] as? String == Self.syntheticFLOEKey)
        #expect(file["floe_header"] as? String == Self.syntheticFLOEHeader)
    }
    
    @Test("A FLOE media source with invalid hashes is rejected by FFI parsing")
    func floeInvalidHashes() throws {
        let invalidHashValues: [Any] = [
            NSNull(),
            "not-an-object",
            ["sha256": "not valid base64!!!"],
            ["sha256": "AAAA"]
        ]
        
        for invalidHashes in invalidHashValues {
            let inputJSON = try makeEncryptedSourceJSON(url: "mxc://notareal.hs/floe-invalid-hash",
                                                        version: "com.beeper.floe.v1",
                                                        extraFields: [
                                                            "floe_key": Self.syntheticFLOEKey,
                                                            "floe_header": Self.syntheticFLOEHeader,
                                                            "hashes": invalidHashes
                                                        ])
            #expect(throws: Error.self) {
                _ = try MediaSource.fromJson(json: inputJSON)
            }
        }
    }
    
    @Test("V2, speculative v3, and unknown versions still require hashes during FFI parsing")
    func nonFLOEVersionsOmittedHashes() throws {
        let v2MissingHashes = try makeEncryptedSourceJSON(url: "mxc://notareal.hs/v2-missing-hashes",
                                                          version: "v2",
                                                          extraFields: Self.syntheticV2Fields)
        #expect(throws: Error.self) {
            _ = try MediaSource.fromJson(json: v2MissingHashes)
        }
        
        for version in ["v3", "com.beeper.floe.v2", "local.dev.custom"] {
            let missingHashes = try makeEncryptedSourceJSON(url: "mxc://notareal.hs/unknown-missing-hashes",
                                                            version: version,
                                                            extraFields: [
                                                                "floe_key": Self.syntheticFLOEKey,
                                                                "floe_header": Self.syntheticFLOEHeader
                                                            ])
            #expect(throws: Error.self) {
                _ = try MediaSource.fromJson(json: missingHashes)
            }
        }
    }
    
    @Test("A standard V2 encrypted media source with SHA-256 continues to roundtrip through FFI")
    func v2WithSHA256() throws {
        let mxcURL = "mxc://notareal.hs/v2-valid"
        var fields = Self.syntheticV2Fields
        fields["hashes"] = ["sha256": Self.syntheticSHA256]
        
        let inputJSON = try makeEncryptedSourceJSON(url: mxcURL, version: "v2", extraFields: fields)
        let mediaSource = try MediaSource.fromJson(json: inputJSON)
        #expect(mediaSource.url() == mxcURL)
        
        let file = try decodeEncryptedFileObject(from: mediaSource.toJson())
        #expect(file["v"] as? String == "v2")
        let hashes = try #require(file["hashes"] as? [String: String])
        #expect(hashes["sha256"] == Self.syntheticSHA256)
    }
    
    // MARK: - Helpers
    
    private static let syntheticFLOEKey = "igAFh5gtEMIC+jDZ1pY9u1sOgsEAnqsbbPu3+vqjFO0"
    private static let syntheticFLOEHeader =
        "AAAAABAAAAAAIEAEdNga2y5bl1DLr4SWyc5LqujDxTe11MvN0/xV0PaNbDEf641UUqBZ19mMpJnNOIXK3dge5cevhV/a7rwfS6E"
    private static let syntheticSHA256 = "Yb1ZnFrVyRHQYKz4MIRyJG9vFIrjdCrBGCXR9wBmlLo"
    
    private static let syntheticV2Fields: [String: Any] = [
        "key": [
            "kty": "oct",
            "key_ops": ["encrypt", "decrypt"],
            "alg": "A256CTR",
            "k": "TLlG_OpX807zzQuuwv4QZGJ21_u7weemFGYJFszMn9A",
            "ext": true
        ],
        "iv": "S22dq3NAX8wAAAAAAAAAAA"
    ]
    
    private func makeEncryptedSourceJSON(url: String, version: String, extraFields: [String: Any]) throws -> String {
        var fileObject: [String: Any] = [
            "url": url,
            "v": version
        ]
        for (key, value) in extraFields {
            fileObject[key] = value
        }
        let payload: [String: Any] = ["file": fileObject]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try #require(String(data: data, encoding: .utf8))
    }
    
    private func decodeEncryptedFileObject(from json: String) throws -> [String: Any] {
        let data = try #require(json.data(using: .utf8))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["file"] as? [String: Any])
    }
}
