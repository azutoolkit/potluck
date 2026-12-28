module Potluck
  # A file of a training run. Everybody may have it, that is the point.
  struct Blobs::ShowEndpoint
    include Azu::Endpoint(Blobs::ShowRequest, Azu::Response::Stream)

    get "/blobs/:sha256"
    public!
    description "A file of a training run, by its SHA-256."

    def call : Azu::Response::Stream
      path = Blobs.path(show_request.sha256)
      raise Azu::Response::NotFound.new("/blobs/#{show_request.sha256}") unless File.file?(path)
      # Never shown as a page: contributors made some of these files.
      header "Content-Disposition", %(attachment; filename="#{show_request.sha256}")
      header "X-Content-Type-Options", "nosniff"
      header "Cache-Control", "public, max-age=31536000, immutable"
      Azu::Response::Stream.new("application/octet-stream") { |io| File.open(path) { |file| IO.copy(file, io) } }
    end
  end
end
