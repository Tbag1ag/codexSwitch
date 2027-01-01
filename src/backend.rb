# frozen_string_literal: true

# Resolve only known locations, verify upstream's signing identity before use.
module Backend
  class Unavailable < StandardError; end
  REQUIREMENT = 'anchor apple generic and certificate leaf[subject.OU] = "Y5PE65HELJ" and identifier "CodexBarCLI"'
  PATHS = [
    '/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI',
    File.expand_path('~/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI'),
    File.expand_path('~/Library/Application Support/codexSwitch/bin/CodexBarCLI'),
    '/opt/homebrew/bin/codexbar', '/usr/local/bin/codexbar'
  ].freeze

  def self.cli
    return @path if @path
    PATHS.each do |candidate|
      next unless File.file?(candidate) && File.executable?(candidate)
      path = File.realpath(candidate)
      next unless system('/usr/bin/codesign', '--verify', '--strict', "-R=#{REQUIREMENT}", path,
                         out: File::NULL, err: File::NULL)
      return @path = path
    rescue SystemCallError
      next
    end
    raise Unavailable, '请先安装官方 CodexBar 并添加账号'
  end
end
