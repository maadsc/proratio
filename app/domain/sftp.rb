# File exchanges with the bank (statements in) and the accounting firm
# (journals out). Same interface for a real SFTP server and a local folder,
# chosen by configuration.
module Sftp
  module_function

  def gateway
    config = Rails.configuration.x.sftp
    if config.host.present?
      NetSftpGateway.new(host: config.host, user: ENV.fetch("SFTP_USER"), key_data: ENV.fetch("SFTP_PRIVATE_KEY"),
                         known_hosts: ENV.fetch("SFTP_KNOWN_HOSTS_FILE"), root: ENV.fetch("SFTP_ROOT", "."))
    else
      LocalGateway.new(root: config.local_root)
    end
  end

  # Writes to a temporary name, then renames: the reader on the other side
  # never sees a half-written file (rename is atomic on the server). A
  # .sha256 sidecar lets it verify the content.
  def upload_atomically(gateway, path, content)
    checksum = Digest::SHA256.hexdigest(content)
    gateway.write("#{path}.part", content)
    gateway.move("#{path}.part", path)
    gateway.write("#{path}.sha256", "#{checksum}  #{File.basename(path)}\n")
    checksum
  end
end
