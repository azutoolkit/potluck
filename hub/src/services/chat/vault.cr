require "openssl/cipher"
require "openssl/hmac"

module Potluck
  # Encrypts chats before they reach the database (AES-256-GCM). Each chat has a key of its own, made from CHAT_SECRET
  # and the chat's id, so a text moved to another chat does not open.
  module Vault
    class Broken < Exception
    end

    def self.seal(chat_id : Int64, text : String) : String
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = key(chat_id)
      iv = cipher.random_iv
      sealed = IO::Memory.new
      sealed.write(iv)
      sealed.write(cipher.update(text)) unless text.empty?
      sealed.write(cipher.final)
      sealed.write(cipher.gcm_tag)
      Base64.strict_encode(sealed.to_slice)
    end

    def self.open(chat_id : Int64, sealed : String) : String
      bytes = Base64.decode(sealed)
      raise Broken.new("The text is too short") if bytes.size < 28
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.decrypt
      cipher.key = key(chat_id)
      cipher.iv = bytes[0, 12]
      cipher.gcm_tag = bytes[-16, 16]
      text = IO::Memory.new
      body = bytes[12, bytes.size - 28]
      text.write(cipher.update(body)) unless body.empty?
      text.write(cipher.final)
      text.to_s
    rescue OpenSSL::Error | Base64::Error
      raise Broken.new("The text was changed, or CHAT_SECRET is another one")
    end

    private def self.key(chat_id : Int64) : Bytes
      OpenSSL::HMAC.digest(:sha256, secret, "potluck/chat/#{chat_id}")
    end

    class_getter secret : String { Azu::Env.secret("CHAT_SECRET") }
  end
end
