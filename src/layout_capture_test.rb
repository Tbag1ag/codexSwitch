# frozen_string_literal: true
require_relative 'layout_capture'

class LayoutFixture < LayoutCapture
  attr_reader :actions, :open
  def initialize(problem=nil, folded=true)
    super()
    @problem=problem
    @open={'置顶'=>!folded,'🧩 临时'=>true,'项目'=>!folded,'备选'=>!folded,'最近'=>true}
    @open.delete('项目') if @problem==:no_projects
    @actions=[]
    @reads=0
  end

  def prepare
    raise Permission if @problem==:denied
  end

  def sleep(_); end

  def node(role,name=nil,children=[],ref=nil,states=[])
    {'role'=>role,'name'=>name,'children'=>children,'ref_id'=>ref,'states'=>states}
  end

  def heading(name)
    state=@open.fetch(name) ? ['expanded'] : []
    state << 'disabled' if @problem==:disabled
    button=node('button',name,[],"header-#{name}-#{@reads}",state)
    button['ref_id']='ambiguous' if @problem==:duplicate_ref
    node('heading',name,[button])
  end

  def row(name,project=false)
    controls=project ? [node('combobox','项目选项')] : [node('button','置顶聊天',[],'never-pin')]
    parts=[node('button',name,controls,'never-navigate')]
    parts << node('list',nil,[row('内部会话')]) if project && @problem!=:empty_project
    node('group',nil,parts)
  end

  def snapshot
    @reads+=1
    nodes=[]
    @open.each do |name,visible|
      nodes << heading(name)
      if name=='🧩 临时' || name=='备选' || (name=='置顶' && @problem==:conflict)
        nodes << node('combobox',"#{name} 的选项")
        nodes << node('button',"在 #{name} 中创建新聊天") unless @problem==:missing_control
      end
      next unless visible
      case name
      when '置顶'
        items=[row('乙'),row('甲')]
        items << node('group',nil,[node('list',nil,[row('无父级')])]) if @problem==:orphan_list
        items=[] if @problem==:blank
        items << node('button','显示更多') if @problem==:paginated
        nodes << node('list',nil,items,nil,@problem==:busy ? ['busy'] : [])
        nodes << node('button','查看更多') if @problem==:truncated
        nodes << node('list',nil,[row('甲')]) if @problem==:double_list
      when '🧩 临时'
        nodes << node('list',nil,[row('组内项目',true),row('组内会话')])
      when '项目'
        nodes << node('statictext','没有项目')
      when '备选'
        nodes << node('list',nil,[node('group',nil,[node('statictext','将聊天、页面或项目拖放到这里')])])
      when '最近'
        nodes << node('list',nil,[row(@problem==:changed && @reads>1 ? '变化' : '普通会话')])
      end
    end
    nodes << heading('置顶') if @problem==:duplicate
    children=[node('navigation','聊天历史记录',nodes)]
    children << node('alert','分区更新未成功') if @problem==:toast && @actions.any?
    node('window','ChatGPT',children)
  end

  def press(ref)
    key=@open.keys.find{|name|ref=="header-#{name}-#{@reads}"}
    raise 'unexpected click or stale reference' unless key
    @actions << key
    @open[key]=!@open[key] unless @problem==:stuck
    snapshot
  end
end

def thread(title)
  {'title'=>title,'type'=>'thread'}
end

def check_failed(fixture,problem)
  fixture.capture_layout
  raise "accepted unsafe layout: #{problem}"
rescue SidebarCheck::Permission
  raise unless problem==:denied
rescue SidebarCheck::Failure
  raise if problem==:denied
end

[true,false].each do |folded|
  [nil,:no_projects,:empty_project].each do |problem|
    fixture=LayoutFixture.new(problem,folded)
    original=fixture.open.dup
    layout=fixture.capture_layout
    expected=%w[pinned custom:🧩\ 临时 threads custom:备选 chats]
    expected.delete('threads') if problem==:no_projects
    raise unless layout['order']==expected
    raise unless layout['pinned']=={'open'=>!folded,'items'=>[thread('乙'),thread('甲')]}
    raise unless layout['threads']=={'open'=>!folded && problem!=:no_projects,'items'=>[]}
    raise unless layout['chats']=={'open'=>true,'items'=>[thread('普通会话')]}
    raise unless layout['sections']==[
      {'name'=>'🧩 临时','open'=>true,'items'=>[{'title'=>'组内项目','type'=>'project'},thread('组内会话')]},
      {'name'=>'备选','open'=>!folded,'items'=>[]}
    ]
    raise unless fixture.open==original
    raise unless fixture.actions==original.reject{|_,open|open}.keys.flat_map{|k|[k,k]}
    raise if JSON.generate(layout).match?(/内部会话|ref_id|never-|置顶聊天/)
  end
end
puts 'PASS source order, hidden sections, empty groups, nested projects, no leaked AX data'

[:denied,:duplicate,:disabled,:missing_control,:conflict,:changed,:duplicate_ref].each do |problem|
  fixture=LayoutFixture.new(problem,problem!=:changed)
  check_failed(fixture,problem)
  raise unless fixture.actions.empty?
end
[:stuck,:busy,:blank,:toast,:double_list,:paginated,:truncated,:orphan_list].each do |problem|
  fixture=LayoutFixture.new(problem)
  original=fixture.open.dup
  check_failed(fixture,problem)
  raise unless fixture.open==original
  raise unless fixture.actions==['置顶']*(problem==:stuck ? 1 : 2)
end
puts 'PASS reject missing permissions, ambiguous headings, partial or changing lists and errors; restore original disclosure'

class PageFixture < LayoutFixture
  attr_reader :all_shown
  attr_accessor :moved
  def initialize(expanded=true,all_shown=true,problem=nil)
    super(problem,false)
    @all_shown=all_shown
    @open['🧩 临时']=expanded
  end

  def snapshot
    tree=super
    nodes=tree['children'].first['children']
    if @open['🧩 临时']
      heading=nodes.index{|n|n['name']=='🧩 临时'}
      list=nodes.drop(heading).find{|n|n['role']=='list'}
      count=@all_shown ? 12 : 10
      rows=(1..count).map{|n|row("对话#{n}")}
      rows[0]=row('显示更多')
      rows[1]=row('收起')
      rows[2]=row('Show more details')
      rows[3]=row('变化') if @problem==:prefix && @all_shown
      marker=node('group',nil,[node('button',@all_shown ? '收起' : '显示更多',[],"page-#{@reads}",@all_shown ? ['expanded'] : [])])
      rows << marker unless @moved
      rows << marker.dup if @problem==:repeated
      list['children']=rows
    end
    nodes.last['children'] << node('group',nil,[node('button','显示更多',[],"ignored-#{@reads}")])
    tree
  end

  def press(ref)
    return super unless ref=="page-#{@reads}"
    @actions << (@all_shown ? '收起' : '显示更多')
    @all_shown=!@all_shown unless @problem==:blocked
    snapshot
  end
end

[true,false].product([true,false]).each do |open,all|
  f=PageFixture.new(open,all)
  data=f.capture_layout
  titles=data['sections'].first['items'].map{|i|i['title']}
  expected=['显示更多','收起','Show more details']+(4..12).map{|n|"对话#{n}"}
  raise 'pager mistaken for conversation' unless titles==expected
  raise 'recent pagination was not ignored' unless data['chats']['items']==[thread('普通会话')]
  raise unless f.open['🧩 临时']==open && f.all_shown==all
  paging=all ? [] : ['显示更多','收起']
  raise unless f.actions==(open ? paging : ['🧩 临时']+paging+['🧩 临时'])
end
[:blocked,:prefix,:repeated].each do |problem|
  f=PageFixture.new(true,false,problem)
  check_failed(f,problem)
  raise if f.all_shown
  raise if problem==:repeated && !f.actions.empty?
end
f=PageFixture.new(true,false)
f.with_full_page('custom:🧩 临时',f.layout_parts(f.snapshot)) do |parts|
  raise unless f.layout_rows('custom:🧩 临时',parts['custom:🧩 临时']).size==12
  f.moved=true
end
raise unless f.actions==['显示更多']
puts 'PASS 12 real items, no phantom 13th, same-name chats, hidden and expanded pages, no blind retry'

require_relative 'layout_plan'
class ExpandDisplayFixture < PageFixture
  def snapshot
    tree=super
    flatten(tree).each do |n|
      next unless n['role']=='button' && n['name']=='显示更多'
      n['name']='展开显示'
      n.delete('states') if n['children'].empty?
    end
    tree
  end
end
f=ExpandDisplayFixture.new(false,false)
layout=f.capture_layout
raise unless LayoutPlan.new(layout,layout).actions.empty?
rows=layout['sections'].first['items']
raise 'hidden items missing' unless rows.size==12 && rows.last==thread('对话12')
raise 'removed a real conversation' unless rows.first==thread('展开显示')
raise 'false recent' unless layout['chats']['items']==[thread('普通会话')]
raise 'folded list changed' if f.open['🧩 临时'] || f.all_shown
puts 'PASS two 展开显示 buttons, real same-title chat, and 12 items including hidden rows'

# If a future client uses another more-items label, the bare control must not become a
# fake conversation or silently truncate a managed list.
class UnknownPager < PageFixture
  def snapshot
    tree=super
    flatten(tree).each{|n|n['name']='更多内容…' if n['ref_id'].to_s.start_with?('page-')}
    tree
  end
end
unknown=UnknownPager.new(true,false)
check_failed(unknown,:unknown_pager)
raise unless unknown.actions.empty?
puts 'PASS unknown footer rejected before any move'
