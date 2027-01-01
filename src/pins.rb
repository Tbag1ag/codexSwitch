# frozen_string_literal: true
require_relative 'verify'

class PinCheck < SidebarCheck
  TITLES = { pinned: ['置顶','Pinned'], recent: ['最近','Recents','Recent'] }.freeze
  PIN = ['置顶聊天','Pin chat'].freeze
  UNPIN = ['取消置顶聊天','Unpin chat'].freeze
  MORE = /\A(?:显示更多|查看更多|显示全部|展开全部|加载更多|Show more|See more|Show all|Load more)(?:[[:space:]…(]|$)/i
  def initialize
    super(:discover)
  end

  def actionable?(node)
    node && node['ref_id'].is_a?(String) && !node['ref_id'].empty? &&
      (Array(node['states']) & %w[disabled hidden invisible]).empty?
  end

  def navigation(tree, check_errors=true)
    all=flatten(tree)
    nav=all.select{|n|n['role']=='navigation' && ['聊天历史记录','Chat history'].include?(n['name'])}
    raise Failure unless nav.size==1 && (Array(nav.first['states']) & %w[hidden invisible]).empty?
    if check_errors
      all.each do |n|
        next unless n['role']=='alert' || (n['role']=='group' && n['name'].to_s.match?(/^(通知|Notifications)/))
        raise Failure if flatten(n).any?{|c|c['name'].to_s.match?(/分区更新未成功|无法更新分区|置顶.*(?:未成功|失败)|无法置顶|Failed to (?:pin|update section)/i)}
      end
    end
    flatten(nav.first)
  end

end
