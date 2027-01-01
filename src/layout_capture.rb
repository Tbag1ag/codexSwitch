# frozen_string_literal: true
require_relative 'pins'

# A transient accessibility tree stays in memory. Persist only ordered
# top-level titles, their types and the original disclosure states.
class LayoutCapture < PinCheck
  SYSTEM_NAMES = {
    'pinned'=>%w[置顶 Pinned], 'threads'=>%w[项目 Projects],
    'chats'=>%w[最近 最近聊天 Recents Recent Chats], 'agents'=>%w[智能体 Agents]
  }.freeze
  EMPTY_SYSTEM = {
    'threads'=>['没有项目','暂无项目','无项目','No projects'],
    'pinned'=>['暂无置顶聊天','没有置顶聊天','No pinned chats'],
    'chats'=>['暂无聊天','没有聊天','无聊天','No chats'],
    'agents'=>['暂无智能体','No agents']
  }.freeze
  BLOCKED=%w[hidden invisible busy].freeze
  PAGE_MORE=['展开显示','显示更多','查看更多','显示全部','展开全部','Show more','See more','Show all'].freeze
  PAGE_LESS=['收起','显示较少','Show less','See less','Collapse'].freeze
  class Pending < Failure; end

  # The section's button, never a button in one of its child rows.
  def layout_parts(tree,check_errors=true)
    nav=navigation(tree,check_errors)
    parts={}
    nav.each_with_index do |node,index|
      next unless node['role']=='heading'
      title=node['name']
      raise Failure,'侧栏标题缺失' unless title.is_a?(String) && !norm(title).empty?
      inner=flatten(node)
      controls=inner.select{|item| item['role']=='button' && item['name']==title}
      raise Failure,'无法识别侧栏标题按钮' unless controls.size==1 && actionable?(controls.first)
      raise Failure,'标题按钮引用重复' unless nav.one?{|item|item['ref_id']==controls.first['ref_id']}
      body=nav.drop(index+inner.size).take_while{|n|n['role']!='heading'}
      header=body.take_while{|n|n['role']!='list'}
      key=SYSTEM_NAMES.find{|_,labels|labels.include?(title)}&.first
      opts=header.count{|n|n['role']=='combobox' && [norm("#{title} 的选项"),norm("Options for #{title}")].include?(norm(n['name']))}
      create=header.count{|n|n['role']=='button' && [norm("在 #{title} 中创建新聊天"),norm("New chat in #{title}")].include?(norm(n['name']))}
      if key
        raise Failure,'系统分区和自定义分区同名' if opts>0 && create>0
      else
        raise Failure,'分区控件不完整，未识别到自定义分区' unless opts==1 && create==1
        key="custom:#{title}"
      end
      raise Failure,'分区标题重复，无法匹配' if parts.key?(key)
      parts[key]={name:title,ref:controls.first['ref_id'],
                  open:Array(controls.first['states']).include?('expanded'),body:body}
    end
    raise Failure,'侧栏未完整加载' if parts.empty? || (parts.keys & %w[pinned threads chats]).empty?
    parts
  end

  def system_empty?(nodes,key)
    messages=EMPTY_SYSTEM.fetch(key,[])
    hints=nodes.select{|n|n['role']=='statictext'}.map{|n|norm(n['name'] || n['value'])}
    hints.size==1 && messages.include?(hints.first) && nodes.none?{|n|n['role']=='button' || n['role']=='progressindicator' || !(Array(n['states']) & BLOCKED).empty?}
  end

  # The final AX group contains exactly one bare disclosure button. Real
  # conversations, including ones named "收起", have their own row actions.
  def page_control(row,main,nodes,last)
    label=main['name']
    return if nodes.any?{|n|n!=main && %w[button combobox list].include?(n['role'])}
    bare=row['role']=='group' && nodes.size==2 && nodes.last.equal?(main)
    return unless (bare && label.match?(/\A(?:更多|展开|显示|加载|查看|Show |Load |See )/i)) || PAGE_LESS.include?(label) || PAGE_MORE.include?(label) || MORE.match?(label)
    expanded=Array(main['states']).include?('expanded')
    unless last && bare && actionable?(main) &&
        (expanded ? PAGE_LESS : PAGE_MORE).include?(label)
      raise Failure,'分页按钮位置或状态不明确'
    end
    {expanded:expanded,ref:main['ref_id']}
  end

  def layout_page(key,part)
    raise Pending,'分区未展开' unless part[:open]
    body=part[:body]
    list=body.find{|n|n['role']=='list'}
    unless list
      return [[],nil] if system_empty?(body.reject{|n|n['role']=='button'},key)
      raise Pending,'分区列表尚未加载'
    end
    raise Pending,'列表状态尚未稳定' unless (Array(list['states']) & BLOCKED).empty?
    offset=body.index(list)
    outside=body.take(offset)+body.drop(offset+flatten(list).size)
    raise Failure,'多重分区列表无法确认' if outside.any?{|n|n['role']=='list'}
    if key!='chats' && outside.any?{|n|n['role']=='button' && (PAGE_MORE.include?(n['name']) || MORE.match?(n['name'].to_s))}
      raise Failure,'列表存在更多条目，未获取完整布局'
    end
    return [[],nil] if confirmed_empty?(list) || system_empty?(flatten(list),key)
    children=list['children']
    raise Pending,'未读取到条目或空分区提示' unless children.is_a?(Array) && !children.empty?
    pager=nil
    rows=children.each_with_index.map do |row,index|
      raise Pending,'分区行尚未加载' unless (Array(row['states']) & BLOCKED).empty?
      nodes=flatten(row)
      main=nodes.take_while{|n|n['role']!='list'}.find{|n|n['role']=='button'}
      raise Pending,'分区行未显示完整' unless main && (Array(main['states']) & BLOCKED).empty? && main['name'].is_a?(String) && !norm(main['name']).empty?
      title=main['name']
      control=page_control(row,main,nodes,index==children.length-1)
      if control
        pager=control
        next
      end
      raise Failure,'无法区分标题与操作按钮' if PIN.include?(title) || UNPIN.include?(title)
      # The project's own row contains a combobox; project conversations
      # appear as a nested list and are not children of the section.
      descendants=flatten(main).drop(1)
      project=key=='threads' || descendants.any?{|n|n['role']=='combobox'} || nodes.any?{|n|n['role']=='list'}
      {title:title,type:project ? 'project' : 'thread',ref:main['ref_id'],button:main,nodes:nodes}
    end.compact
    raise Pending,'尚未显示分页内容' if rows.empty?
    [rows,pager]
  end

  def layout_rows(key,part)
    layout_page(key,part).first
  end

  def page_frame(key,parts,check_errors=true)
    fresh=checked_frame(parts,check_errors)
    raise Failure,'分页时开合状态变化' unless frame_states(parts)==frame_states(fresh)
    rows,control=layout_page(key,fresh.fetch(key))
    if control && fresh.values.sum{|p|p[:body].count{|n|n['ref_id']==control[:ref]}+(p[:ref]==control[:ref] ? 1 : 0)}!=1
      raise Failure,'分页按钮引用重复'
    end
    [fresh,rows.map{|r|[r[:type],r[:title]]},control]
  end

  def with_full_page(key,parts)
    initial,pager=layout_page(key,parts.fetch(key))
    return yield(parts) if key=='chats' || !pager || pager[:expanded]
    _,before,control=page_frame(key,parts)
    unless control && !control[:expanded] && before==initial.map{|r|[r[:type],r[:title]]}
      raise Failure,'分页前列表已变化'
    end
    begin
      press(control[:ref])
      previous=nil
      10.times do
        sleep 0.14
        begin
          fresh,items,marker=page_frame(key,parts)
        rescue Pending
          previous=nil
          next
        end
        if marker && marker[:expanded] && items.size>before.size && items.take(before.size)==before
          return yield(fresh) if previous==items
          previous=items
        else
          previous=nil
        end
      end
      raise Failure,'未能核实完整分页内容'
    ensure
      # A move can leave too few rows for a pager. Never toggle a button
      # that has disappeared, or one that is already collapsed.
      _,_,now=page_frame(key,parts,false)
      if now && now[:expanded]
        press(now[:ref])
        10.times do
          sleep 0.14
          _,_,now=page_frame(key,parts,false)
          break unless now && now[:expanded]
        end
        raise Failure,'未能恢复分页状态' if now && now[:expanded]
      end
    end
  end

  def layout_items(key,part)
    layout_rows(key,part).map{|r|{'title'=>r.fetch(:title),'type'=>r.fetch(:type)}}
  end

  def read_visible(parts)
    parts.each_with_object({}) do |(key,part),result|
      result[key]=layout_items(key,part) if part[:open]
    end
  end

  def checked_frame(expected,check_errors=true)
    frame=layout_parts(snapshot,check_errors)
    raise Failure,'采集期间分区集合或顺序发生变化' unless frame.keys==expected.keys
    frame
  end

  def frame_states(parts)
    parts.transform_values{|part| part[:open]}
  end

  def collect_closed(key,original)
    start=checked_frame(original)
    raise Failure,'用户已改动开合状态，已停止' unless frame_states(start)==frame_states(original)
    raise Failure,'无法安全展开分区' if start.fetch(key)[:open]
    wanted=frame_states(original).merge(key=>true)
    begin
      press(start.fetch(key).fetch(:ref))
      last=nil
      8.times do
        sleep 0.14
        frame=checked_frame(original)
        next unless frame_states(frame)==wanted
        begin
          current=layout_items(key,frame.fetch(key))
        rescue Pending
          last=nil
          next
        end
        if last==current
          return with_full_page(key,frame){|view|layout_items(key,view.fetch(key))}
        end
        last=current
      end
      raise Failure,'未取得稳定的展开列表'
    ensure
      # Only undo our own expansion on the exact same unique heading.
      now=checked_frame(original,false)
      if now.fetch(key)[:open]
        press(now.fetch(key).fetch(:ref))
        8.times do
          sleep 0.12
          now=checked_frame(original,false)
          break unless now.fetch(key)[:open]
        end
        raise Failure,'未能恢复原折叠状态' if now.fetch(key)[:open]
      end
    end
  end

  def capture_layout
    prepare
    original=layout_parts(snapshot)
    base=read_visible(original)
    contents=base.dup
    original.each do |key,part|
      contents[key]=if part[:open]
        with_full_page(key,original){|view|layout_items(key,view.fetch(key))}
      else
        collect_closed(key,original)
      end
    end
    sleep 0.2
    final=checked_frame(original)
    raise Failure,'采集期间侧栏发生变化，请重试' unless frame_states(original)==frame_states(final) && read_visible(final)==base
    result={'order'=>original.keys,'sections'=>[]}
    %w[pinned threads chats].each{|key|result[key]={'open'=>false,'items'=>[]}}
    original.each do |key,part|
      payload={'open'=>part[:open],'items'=>contents.fetch(key)}
      if key.start_with?('custom:')
        result['sections']<<{'name'=>part[:name]}.merge(payload)
      else
        result[key]=payload
      end
    end
    result
  end
end

if __FILE__==$0
  begin
    puts JSON.generate(LayoutCapture.new.capture_layout)
  rescue SidebarCheck::Permission
    warn '未授权辅助功能，未采集布局'
    exit 3
  rescue SidebarCheck::Failure=>e
    warn(e.message==e.class.to_s ? '读取侧栏失败，未采集布局' : e.message)
    exit 1
  rescue StandardError
    warn '无法完整采集侧栏，已停止'
    exit 1
  end
end
