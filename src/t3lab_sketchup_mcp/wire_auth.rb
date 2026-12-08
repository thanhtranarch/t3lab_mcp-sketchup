require 'securerandom'

# Wire protocol 1: every request line carries the token of %APPDATA%/T3LabSketchUp/auth_token as top-level "auth"
# (the same rule as the T3Lab Revit / CAD add-ins; T3Lab Harness reads that file, never writes it). Without the right
# token, health answers only who we are ({app, version, pid, port, protocol, auth_required, authorized: false}) and every
# other method is refused with {code: -32001, error_code: "unauthorized"}; nothing runs.
# One token for every SketchUp window of this user: the first extension to start writes it, the others read it, so the
# bridge and the Harness need one file whichever window they talk to.
module T3Lab
  module SketchUpMCP
    module WireAuth
      PROTOCOL = 1
      TOKEN_RE = /\A[0-9a-f]{64}\z/.freeze
      UNAUTHORIZED = -32_001

      module_function

      def dir
        File.join(ENV['APPDATA'] || Dir.home, 'T3LabSketchUp')
      end

      def file
        File.join(dir, 'auth_token')
      end

      # The token of this process: the file's when it holds a valid one, else a new random one written there.
      def token
        @token ||= load_or_create
      end

      def reset!
        @token = nil
      end

      def load_or_create
        existing = read
        return existing if existing

        t = SecureRandom.hex(32)
        Dir.mkdir(dir) unless Dir.exist?(dir)
        # [ASSUMPTION] %APPDATA% is readable by this Windows user only (the default ACL of the profile); chmod is a
        # no-op on Windows and keeps the file private on macOS.
        File.open(file, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(t) }
        begin
          File.chmod(0o600, file)
        rescue SystemCallError
          nil
        end
        # two windows starting at once: keep whichever token landed in the file
        read || t
      rescue SystemCallError, IOError => e
        Log.error("auth_token: #{e.message}") if defined?(Log)
        @fallback ||= SecureRandom.hex(32)   # no file: only callers that cannot read it are refused, which is safe
      end

      def read
        t = File.read(file, mode: 'r:bom|utf-8').strip
        TOKEN_RE.match?(t) ? t : nil
      rescue SystemCallError, IOError
        nil
      end

      # Constant-time compare of what the request carried with our token.
      def authorized?(given)
        return false unless given.is_a?(String) && given.bytesize == token.bytesize

        diff = 0
        given.bytes.zip(token.bytes) { |a, b| diff |= a ^ b }
        diff.zero?
      end
    end
  end
end
