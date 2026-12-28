require "digest/sha256"

module Potluck
  # Files of training runs, each named by its SHA-256. All of them are public.
  module Blobs
    HEX = /\A[0-9a-f]{64}\z/

    class Refused < Exception
    end

    def self.folder : Path
      Path[Azu::Env.fetch("BLOBS_DIR", "storage/blobs")]
    end

    def self.path(sha256 : String) : Path
      raise Refused.new("That is not a SHA-256") unless sha256.matches?(HEX)
      folder / sha256
    end

    def self.has?(sha256 : String) : Bool
      File.file?(path(sha256))
    end

    def self.size(sha256 : String) : Int64?
      File.info?(path(sha256)).try(&.size)
    end

    # Stores what *io* gives, when it has this hash and is not longer than *limit*.
    def self.put(sha256 : String, io : IO, limit : Int64) : Nil
      target = path(sha256)
      # Read to the end all the same: who still sends when the answer comes sees a broken connection, not the answer.
      return File.open(File::NULL, "w") { |nowhere| copy(io, nowhere, Digest::SHA256.new, limit) } if File.exists?(target)
      Dir.mkdir_p(folder)
      temporary = "#{target}.#{Random::Secure.hex(6)}.part"
      begin
        digest = Digest::SHA256.new
        File.open(temporary, "wb") { |file| copy(io, file, digest, limit) }
        raise Refused.new("The file has another SHA-256") unless digest.hexfinal == sha256
        File.rename(temporary, target)
      ensure
        File.delete?(temporary)
      end
    end

    private def self.copy(from : IO, to : IO, digest : Digest, limit : Int64) : Nil
      buffer = Bytes.new(65_536)
      total = 0_i64
      while (count = from.read(buffer)) > 0
        total += count
        raise Refused.new("The file is too large") if total > limit
        digest.update(buffer[0, count])
        to.write(buffer[0, count])
      end
    end
  end
end
