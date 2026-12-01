#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// MARK: - CryptoSwift Implementation
@_implementationOnly import CryptoSwift
@_implementationOnly import CCryptoBoringSSL

final class BigNum {
    private var bigInt: BigUInteger

    init() {
        self.bigInt = .init()
    }

    init?(data: Data) {
        self.bigInt = .init(data)
    }
    
    private init(_ bigInt: BigUInteger) {
        self.bigInt = bigInt
    }
}

extension BigNum {
    static func randomNumber(lessThan limit: BigNum) -> BigNum {
        .init(BigUInteger.randomInteger(lessThan: limit.bigInt))
    }
    
    static func randomNumber(lessThan limit: UInt64) -> BigNum {
        .init(BigUInteger.randomInteger(lessThan: .init(limit)))
    }
}

extension BigNum {
    var isZero: Bool {
        let isIt = self.bigInt == 0
        
        return isIt
    }

    var bytesCount: Int32 {
        let count = self.bigInt.serialize().count
        
        return .init(count)
    }

    var bitsCount: Int32 {
        let count = self.bigInt.bitWidth

        return .init(count)
    }

    func rand(range: BigNum) -> Bool {
        self.bigInt = CS.BigUInt.randomInteger(lessThan: range.bigInt)
        
        return true
    }

    // Swarm: modular exponentiation in BoringSSL (from swift-crypto), not CryptoSwift's
    // generic big integer. macOS Screen Sharing's sign-in uses a 4096-bit prime;
    // CryptoSwift took about 26 seconds for its key exchange in a Debug build on a Mac,
    // BoringSSL (assembly Montgomery multiplication) takes about 14 milliseconds.
    static func modExp(y: BigNum,
                       g: BigNum,
                       x: BigNum,
                       p: BigNum) -> Bool {
        guard let result = boringModExp(g.bigInt, x.bigInt, p.bigInt) else { return false }
        y.bigInt = result

        return true
    }

    func power(exponent: BigNum, modulus: BigNum) -> BigNum {
        let result = Self.boringModExp(bigInt, exponent.bigInt, modulus.bigInt)
            ?? bigInt.power(exponent.bigInt, modulus: modulus.bigInt)

        return .init(result)
    }

    private static func boringModExp(_ base: BigUInteger, _ exponent: BigUInteger, _ modulus: BigUInteger) -> BigUInteger? {
        guard let ctx = CCryptoBoringSSL_BN_CTX_new() else { return nil }
        defer { CCryptoBoringSSL_BN_CTX_free(ctx) }
        let g = Array(base.serialize()), x = Array(exponent.serialize()), p = Array(modulus.serialize())
        guard let bg = CCryptoBoringSSL_BN_bin2bn(g, g.count, nil),
              let bx = CCryptoBoringSSL_BN_bin2bn(x, x.count, nil),
              let bp = CCryptoBoringSSL_BN_bin2bn(p, p.count, nil),
              let r = CCryptoBoringSSL_BN_new() else { return nil }
        defer { for b in [bg, bx, bp, r] { CCryptoBoringSSL_BN_free(b) } }
        guard CCryptoBoringSSL_BN_mod_exp(r, bg, bx, bp, ctx) == 1 else { return nil }
        var out = [UInt8](repeating: 0, count: Int(CCryptoBoringSSL_BN_num_bytes(r)))
        CCryptoBoringSSL_BN_bn2bin(r, &out)
        return BigUInteger(Data(out))
    }

    func bigEndianData() -> Data? {
        let data = self.bigInt.serialize()
        
        return data
    }
    
    func fixedWidthBigEndianData(length: Int) -> Data? {
        guard length > 0,
              let minimalData = bigEndianData(),
              minimalData.count <= length else {
            return nil
        }

        guard minimalData.count < length else {
            return minimalData
        }

        var paddedData = Data(repeating: 0,
                              count: length - minimalData.count)
        
        paddedData.append(minimalData)

        return paddedData
    }
    
    func isLessThan(_ value: UInt64) -> Bool {
        bigInt < value
    }
}


// MARK: - libtommath Implementation
//@_implementationOnly import libtommath
//
//final class BigNum {
//	private let num: UnsafeMutablePointer<BIGNUM>
//	private let backingDataPointer: UnsafeMutablePointer<UInt8>?
//
//	init() {
//		self.num = BN_new()
//		self.backingDataPointer = nil
//	}
//
//	init?(data: Data) {
//		let dataLength = data.count
//
//		let backingDataPtr = UnsafeMutablePointer<UInt8>.allocate(capacity: dataLength)
//		data.copyBytes(to: backingDataPtr, count: dataLength)
//
//		guard let num = BN_bin2bn(backingDataPtr, .init(dataLength), nil) else {
//			backingDataPtr.deallocate()
//
//			return nil
//		}
//
//		self.num = num
//		self.backingDataPointer = backingDataPtr
//	}
//
//	deinit {
//		backingDataPointer?.deallocate()
//
//		BN_free(num)
//	}
//}
//
//extension BigNum {
//	var isZero: Bool {
//		let isItNum = BN_is_zero(num)
//		let isIt = isItNum != 0
//
//		return isIt
//	}
//
//	var bytesCount: Int32 {
//		let count = BN_num_bytes(num)
//
//		return count
//	}
//
//	var bitsCount: Int32 {
//		let count = BN_num_bits(num)
//
//		return count
//	}
//
//	func rand(range: BigNum) -> Bool {
//		let successNum = BN_rand_range(num, range.num)
//		let success = successNum != 0
//
//		return success
//	}
//
//	static func modExp(y: BigNum,
//					   g: BigNum,
//					   x: BigNum,
//					   p: BigNum) -> Bool {
//		let successNum = BN_mod_exp(y.num,
//									g.num,
//									x.num,
//									p.num)
//
//		let success = successNum != 0
//
//		return success
//	}
//
//	func bigEndianData() -> Data? {
//		let expectedLength = bytesCount
//
//		var data = Data(count: .init(expectedLength))
//
//		let actualLength = data.withUnsafeMutableBytes { dataBufferPtr in
//			guard let dataPtr = dataBufferPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
//				return 0
//			}
//
//			let convertedLength = BN_bn2bin(num, dataPtr)
//
//			return .init(convertedLength)
//		}
//
//		guard actualLength == expectedLength else {
//			return nil
//		}
//
//		return data
//	}
//}
