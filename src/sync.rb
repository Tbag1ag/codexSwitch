# frozen_string_literal: true
require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require_relative 'layout_mirror'

class SidebarSync
  class Error < StandardError; end
  DATABASE = File.expand_path('~/.codex/state_5.sqlite')
  BACKUPS = File.expand_path('~/Library/Application Support/codexSwitch/Layouts')
  SQL = <<~SQL.freeze
    SELECT 'project' AS kind, id, name, 1 AS eligible FROM projects
    UNION ALL
    SELECT 'thread', id, name, (archived=0 AND project_id IS NULL) FROM threads;
  SQL

  def initialize(reader: LayoutMirror.new, database: DATABASE, backups: BACKUPS)
    @reader, @database, @backups = reader, database, backups
  end

  # The caller may only redeem an opaque, single-use ticket from this switch.
  # Backups are never inputs to an automatic sync.
  def bind_client(pid)
    @reader.bind_client(pid)
  end

  def capture_source
    @pending = nil
    @reader.prepare
    @reader.idle_parts
    view = @reader.capture_layout
    index = identify(view)
    raise Error, '切换前的置顶和分区均无条目，已停止' if index[:managed].empty?
    backup('source',view)
    token = Object.new.freeze
    @pending = [token,now,view,index]
    token
  rescue Error
    raise
  rescue SidebarCheck::Permission
    raise Error, '请先允许辅助功能'
  rescue StandardError
    raise Error, '无法确认切换前的完整布局'
  end

  def apply(ticket,&guard)
    token,stamp,source,original = @pending
    @pending = nil
    unless guard && token && token.equal?(ticket) && (now-stamp).between?(0,240)
      raise Error, '本轮切换记录无效或已过期'
    end
    target = ready_target(source,guard)
    check_account(guard)
    destination = identify(target)
    keys = original[:managed] | destination[:managed]
    keys.each do |key|
      # This includes target-only pins or section rows. Unassigning such a row
      # requires positive evidence in the source's Projects or Recent list.
      id = original[:ids][key]
      raise Error, '两边条目身份不一致，已停止同步' unless id && id==destination[:ids][key]
    end
    plan = LayoutPlan.new(source,target).actions
    raise Error, '保留目标账号独有分区，已停止同步' if plan.any?{|a|a['kind']=='delete_empty'}
    raise Error, '目标侧栏缺少条目，已停止同步' if plan.any?{|a|a['kind']=='missing'}
    backup('target',target)
    check_account(guard)
    @reader.mirror(source,target) do
      check_account(guard)
      current = local_ids
      raise Error, '本机条目身份已变化，已停止同步' unless keys.all?{|key|current[key]==original[:ids][key]}
      true
    end || raise(Error,'未能核对同步结果')
  rescue Error
    raise
  rescue SidebarCheck::Permission
    raise Error, '无法访问侧栏，请检查辅助功能权限'
  rescue StandardError
    raise Error, '同步未完成，请核对当前侧栏'
  end

  private

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def check_account(guard)
    raise Error if guard.call==false
  rescue StandardError
    raise Error, '当前账号未确认，已停止同步'
  end

  # Retry observations, never an edit or a failed disclosure restoration.
  def ready_target(source,guard)
    deadline = now+40
    previous = nil
    reads = 0
    12.times do |attempt|
      sleep 0.8 unless attempt.zero?
      break if now>=deadline || reads>=3
      check_account(guard)
      capturing = false
      begin
        @reader.prepare
        parts = @reader.idle_parts
        frame = [parts.keys,@reader.frame_states(parts),@reader.read_visible(parts)]
        if frame!=previous
          previous = frame
          next
        end
        check_account(guard)
        capturing = true
        reads += 1
        target = @reader.capture_layout
        break if now>=deadline
        plan = LayoutPlan.new(source,target).actions
        return target unless plan.any?{|op|op['kind']=='missing'}
        previous = nil
      rescue SidebarCheck::Permission
        raise
      rescue SidebarCheck::Failure => e
        raise if capturing && !e.is_a?(LayoutCapture::Pending)
        previous = nil
      end
    end
    raise Error, '目标侧栏尚未加载完整，已停止同步'
  end

  def key_for(type,title)
    [type,title.unicode_normalize(:nfc).gsub(/[[:space:]]+/,' ').strip]
  end

  def local_ids
    raw,_,status = Open3.capture3('/usr/bin/sqlite3','-init','/dev/null','-readonly',
                                 '-json','-cmd','.timeout 2000',@database,SQL)
    raise Error unless status.success?
    rows = JSON.parse(raw).select{|r|r['name'].is_a?(String) && !r['name'].empty?}
    by_id = rows.group_by{|r|[r['kind'],r['id']]}
    groups = rows.group_by{|r|key_for(r['kind'],r['name'])}
    groups.each_with_object({}) do |(key,items),ids|
      next unless items.one?
      row = items.first
      id = row['id']
      next unless row['eligible']==1 && id.is_a?(String) && !id.strip.empty?
      next unless by_id[[row['kind'],id]].one?
      ids[key] = id
    end
  rescue StandardError
    raise Error, '无法只读核验本机条目标识'
  end

  def identify(view)
    LayoutPlan.new(view,view).actions
    local = local_ids
    ids = {}
    managed = []
    groups = [view.fetch('pinned')] + view.fetch('sections') + view.values_at('threads','chats')
    groups.each_with_index do |group,i|
      group.fetch('items').each do |item|
        key = key_for(item.fetch('type'),item.fetch('title'))
        id = local[key]
        id = nil if ids.key?(key) || (item.key?('id') && item['id']!=id)
        ids[key] = id
        managed << key if i < groups.size-2
      end
    end
    raise Error, '有重名或无法确认身份的条目，已停止同步' unless managed.all?{|key|ids[key]}
    {managed:managed,ids:ids}
  end

  def backup(side,view)
    FileUtils.mkdir_p(@backups,mode:0700)
    raise Error unless File.lstat(@backups).directory? && File.owned?(@backups)
    File.chmod(0700,@backups)
    name = "#{Time.now.utc.strftime('%Y%m%d-%H%M%S')}-#{side}-#{SecureRandom.hex(6)}.json"
    File.open(File.join(@backups,name),File::WRONLY|File::CREAT|File::EXCL,0600) do |file|
      file.write(JSON.generate(view))
      file.flush
      file.fsync
    end
  rescue StandardError
    raise Error, '无法备份本机布局，已停止同步'
  end
end
