# frozen_string_literal: true
require_relative 'layout_editor'

class EditorFixture < LayoutCapture
  include LayoutEditor
  attr_reader :log,:names,:expanded
  def initialize(problem=nil,expanded=true)
    super()
    @names=['旧分区','其他分区']
    @expanded=expanded
    @log=[]
    @problem=problem
    @window='correct'
    @reads=0
  end

  def sleep(_); end

  def node(role,name=nil,children=[],ref=nil,states=[])
    {'role'=>role,'name'=>name,'children'=>children,'ref_id'=>ref,'states'=>states}
  end

  def set_open(key,goal)
    raise unless key=='custom:旧分区'
    @expanded=goal
    layout_parts(snapshot)
  end

  def snapshot
    @reads+=1
    nav=[]
    (['最近']+@names).each do |name|
      expanded=name=='旧分区' ? @expanded : true
      nav << node('heading',name,[node('button',name,[],"heading-#{name}",expanded ? ['expanded'] : [])])
      next if name=='最近'
      nav << node('combobox',"#{name} 的选项",[],"options-#{name}")
      nav << node('button',"在 #{name} 中创建新聊天")
      next unless expanded
      items=[node('statictext','将聊天、页面或项目拖放到这里')]
      items=[] if @problem==:unknown
      items=[node('button','已有会话')] if @problem==:full || (@problem==:arrives && @reads>1) || (@problem==:late && @menu)
      nav << node('list',nil,items)
    end
    window=[node('navigation','聊天历史记录',nav)]
    if @menu
      labels=%w[重命名 排序方式 全部标为已读 归档聊天 新建分区 移除分区]
      labels.delete('移除分区') if @problem==:archive_only
      labels << '重命名' if @problem==:duplicate
      window << node('menu',nil,labels.map{|l|node('menuitem',l,[],l)})
    elsif @editing
      field=node('textbox','分区名称',[],'input',@problem==:blurred ? [] : ['focused']).merge('value'=>@value)
      if @problem==:dialog
        window << node('dialog','新建分区',[field,node('button','创建',[],'create')])
      elsif @problem==:composer
        window << field
      else
        nav << field
      end
    elsif @confirm
      label=@problem==:wrong_dialog ? '其他分区' : '旧分区'
      label='旧分区的副本' if @problem==:similar_dialog
      window << node('dialog',"移除分区「#{label}」？",[node('button','移除分区',[],'remove')])
    end
    node('window','ChatGPT',window)
  end

  def editor_set_value(ref,value)
    raise unless ref=='input'
    @log << 'typed'
    @value=value unless @problem==:noop
  end

  def finish
    @names.delete('旧分区') if @editing=='重命名'
    @names << @value
    @editing=nil
  end

  def desktop(*args)
    return [{'is_focused'=>true,'id'=>@problem==:focus ? 'wrong' : 'correct'}] if args==%w[list-windows --app ChatGPT]
    raise 'unscoped keyboard input' unless args==%w[press return --app ChatGPT --window-id correct]
    @log << 'return'
    finish
  end

  def press(ref)
    @log << ref
    case ref
    when 'options-旧分区'
      @menu=true
    when '重命名','新建分区'
      @menu=false
      @editing=ref
      @value=ref=='重命名' ? '旧分区' : ''
      @value='其他分区' if @problem==:wrong_name
    when '移除分区'
      @menu=false
      if [:confirm,:wrong_dialog,:similar_dialog].include?(@problem)
        @confirm=true
      else
        @names.delete('旧分区')
      end
    when 'remove'
      @confirm=false
      @names.delete('旧分区')
    when 'create'
      finish
    else
      raise 'unexpected click'
    end
    snapshot
  end
end

def must_stop(fixture,action)
  fixture.edit_section(action)
  raise 'accepted unsafe edit'
rescue SidebarCheck::Failure
  raise 'selected archive' if fixture.log.include?('归档聊天')
end

rename={'kind'=>'rename','from'=>'旧分区','to'=>'🧩 新分区'}
create={'kind'=>'create','name'=>'第二个分区'}
remove={'kind'=>'delete_empty','name'=>'旧分区'}
[rename,create].each do |action|
  f=EditorFixture.new
  parts=f.edit_section(action)
  raise unless parts.key?("custom:#{action['to'] || action['name']}")
  raise unless f.log==['options-旧分区',action==rename ? '重命名' : '新建分区','typed','return']
end
f=EditorFixture.new(:dialog)
f.edit_section(create)
raise unless f.log==%w[options-旧分区 新建分区 typed create]
[nil,:confirm].each do |problem|
  f=EditorFixture.new(problem,false)
  f.edit_section(remove)
  raise unless f.names==['其他分区'] && f.log.count('移除分区')==1
end
puts 'PASS inline rename/create, scoped dialog submit, checked empty-section removal'
[:full,:unknown,:arrives,:late,:archive_only].each do |problem|
  f=EditorFixture.new(problem,false)
  must_stop(f,remove)
  raise if f.log.include?('移除分区')
  raise if f.expanded && [:full,:unknown,:arrives].include?(problem)
end
[:wrong_dialog,:similar_dialog].each do |problem|
  f=EditorFixture.new(problem)
  must_stop(f,remove)
  raise if f.log.include?('remove')
end
[:duplicate,:wrong_name,:blurred,:composer,:noop,:focus].each do |problem|
  f=EditorFixture.new(problem)
  must_stop(f,rename)
  raise if f.log.include?('return')
  raise if f.log.include?('typed') && ![:noop,:focus].include?(problem)
end
[create.merge('name'=>'其他分区'),rename.merge('from'=>'最近'),remove.merge('name'=>'最近'),remove.merge('kind'=>'archive')].each do |action|
  f=EditorFixture.new
  must_stop(f,action)
  raise unless f.log.empty?
end
puts 'PASS no archive, no ambiguous menu, no stale or nonempty removal, wrong field/window rejected'
