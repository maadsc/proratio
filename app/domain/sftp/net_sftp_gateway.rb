require "net/sftp"

module Sftp
  # Real SFTP server. Key-based authentication; host key verification is
  # mandatory: an unknown or changed host key fails the connection.
  class NetSftpGateway
    def initialize(host:, user:, key_data:, known_hosts:, port: 22, root: ".")
      @host = host
      @port = port
      @user = user
      @key_data = key_data
      @known_hosts = known_hosts
      @root = root
    end

    def list(dir)
      session { |sftp| sftp.dir.entries(path(dir)).select(&:file?).map(&:name).sort }
    end

    def read(file) = session { |sftp| sftp.download!(path(file)) }

    def write(file, content) = session { |sftp| sftp.file.open(path(file), "w") { |io| io.write(content) } }

    def move(from, to) = session { |sftp| sftp.rename!(path(from), path(to)) }

    private

    def path(relative) = File.join(@root, relative)

    def session(&)
      Net::SFTP.start(@host, @user, port: @port, key_data: [ @key_data ], keys_only: true,
                                    verify_host_key: :always, user_known_hosts_file: @known_hosts,
                                    non_interactive: true, timeout: 15, &)
    end
  end
end
