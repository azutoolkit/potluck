require "openssl"
require "openssl/lib_crypto"
require "./canonical"

lib LibCrypto
  EVP_PKEY_ED25519 = 1087
  fun potluck_new_raw_public_key = EVP_PKEY_new_raw_public_key(type : Int32, engine : Void*, key : UInt8*, size : LibC::SizeT) : Void*
  fun potluck_pkey_free = EVP_PKEY_free(key : Void*)
  fun potluck_verify_init = EVP_DigestVerifyInit(ctx : EVP_MD_CTX, pctx : Void**, type : Void*, engine : Void*, key : Void*) : Int32
  fun potluck_verify = EVP_DigestVerify(ctx : EVP_MD_CTX, signature : UInt8*, size : LibC::SizeT, data : UInt8*, length : LibC::SizeT) : Int32
end

module Potluck
  # Ed25519 signatures of contributors' computers. The standard library has no Ed25519, OpenSSL has.
  module Signature
    # What a computer signs: which work this is, what it started from, and the file it made.
    def self.statement(run : String, round : Int32, shard : Int32, start : String, sha256 : String, examples : Int32) : String
      Canonical.dump({type: "potluck/contribution/1", run: run, round: round, shard: shard, start: start, sha256: sha256, examples: examples})
    end

    def self.valid?(public_key : String, signature : String, text : String) : Bool
      key = public_key.hexbytes?
      sent = signature.hexbytes?
      return false unless key && sent && key.size == 32 && sent.size == 64

      pkey = LibCrypto.potluck_new_raw_public_key(LibCrypto::EVP_PKEY_ED25519, Pointer(Void).null, key, key.size)
      return false if pkey.null?
      context = LibCrypto.evp_md_ctx_new
      begin
        # 1 is yes; 0 and below are no or an error, and both are a no here.
        LibCrypto.potluck_verify_init(context, Pointer(Pointer(Void)).null, Pointer(Void).null, Pointer(Void).null, pkey) == 1 &&
          LibCrypto.potluck_verify(context, sent, sent.size, text.to_slice, text.bytesize) == 1
      ensure
        LibCrypto.evp_md_ctx_free(context)
        LibCrypto.potluck_pkey_free(pkey)
      end
    end
  end
end
