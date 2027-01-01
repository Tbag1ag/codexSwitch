# frozen_string_literal: true
require 'json'
require 'open3'
require 'digest'
STDOUT.set_encoding('UTF-8')
STDOUT.sync = true

class SidebarCheck
  class Failure < StandardError; end
  class Permission < Failure; end
  AGENT = %w[/opt/homebrew/bin/agent-desktop /usr/local/bin/agent-desktop].find { |path| File.executable?(path) }
  SNAP = {app: 'ChatGPT', compact: true, max_depth: 34, timeout_ms: 6000}.freeze
  DENIED = '缺少辅助功能权限，尚未完成界面验收。'
  EMPTY_HINTS = ['将聊天、页面或项目拖放到这里','Drop chats, pages, or projects here'].freeze

  def confirmed_empty?(list)
    children=list.fetch('children',[])
    return false unless children.size==1
    nodes=flatten(children.first)
    labels=nodes.select{|n|n['role']=='statictext'}.map{|n|norm(n['name'] || n['value'])}
    labels.size==1 && EMPTY_HINTS.include?(labels.first) &&
      nodes.all?{|n|%w[group statictext].include?(n['role']) && (Array(n['states']) & %w[hidden invisible busy]).empty?}
  end

  def initialize(_spec); end

  def norm(value)
    value.to_s.gsub(/[[:space:]]+/, ' ').strip
  end

  def desktop(*args)
    raise Failure, '未安装 agent-desktop，无法实测' unless AGENT
    raw, _, status = Open3.capture3(AGENT, *args, '--session', "sidebar-verify-#{Process.pid}")
    parsed = JSON.parse(raw.force_encoding('UTF-8'))
    raise Permission, DENIED if parsed.dig('error', 'code').to_s.match?(/PERM_DENIED|PERMISSION_DENIED/)
    raise Failure, '未能读取或操作窗口，请保持主窗口可见' unless status.success? && parsed['ok']
    parsed.fetch('data')
  rescue Errno::ENOENT
    raise Failure, '未安装 agent-desktop，无法实测'
  end

  def bind_client(pid)
    raise Failure unless pid.to_s.match?(/\A[1-9]\d*\z/)
    @client_pid = pid.to_s
    @window = nil
  end

  def prepare
    raise Permission, DENIED unless desktop('status').dig('permissions','accessibility','state') == 'granted'
    windows = desktop('list-windows','--app','ChatGPT').select do |w|
      @client_pid && w['pid'].to_s == @client_pid && w['visible'] && !w['minimized'] && w['accessible'] && w.dig('bounds','width').to_f > 500
    end
    windows = windows.select { |w| w['is_focused'] } if windows.size > 1
    raise Failure, '无法确定唯一的 ChatGPT 主窗口' unless windows.size == 1
    @window = windows.first.fetch('id')
  end

  def flatten(node, result=[])
    result << node
    node.fetch('children', []).each { |child| flatten(child, result) }
    result
  end

end
