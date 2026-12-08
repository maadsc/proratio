module Sftp
  # Filesystem implementation of the SFTP gateway, for development and
  # tests. Same interface as NetSftpGateway: list / read / write / move.
  class LocalGateway
    def initialize(root:)
      @root = Pathname(root)
    end

    def list(dir)
      path = resolve(dir)
      return [] unless path.directory?

      path.children.select(&:file?).map { |child| child.basename.to_s }.sort
    end

    def read(path) = resolve(path).binread

    def write(path, content)
      target = resolve(path)
      target.dirname.mkpath
      target.binwrite(content)
    end

    def move(from, to)
      target = resolve(to)
      target.dirname.mkpath
      FileUtils.mv(resolve(from), target)
    end

    private

    # Refuses paths that escape the root (e.g. "../../etc/passwd").
    def resolve(relative)
      root = @root.cleanpath
      path = root.join(relative).cleanpath
      raise ArgumentError, "path escapes the SFTP root: #{relative}" unless path.to_s == root.to_s || path.to_s.start_with?("#{root}/")

      path
    end
  end
end
