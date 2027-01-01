# frozen_string_literal: true
require_relative 'layout_move'

class MoveFixture < LayoutCapture
  include LayoutMove
  attr_reader :events

  def initialize(problem=nil)
    super()
    @problem=problem
    @window='w-main'
    @events=[]
    @epoch=0
    @depth=0
  end

  def sleep(_); end

  def run(from,to,type='thread')
    @from=from
    @type=type
    row={type:type,title:'甲',ref:'row',button:{'ref_id'=>'row','name'=>'甲','role'=>'button'}}
    action={'kind'=>to ? 'move' : 'unassign','from'=>from,'item'=>{'title'=>'甲','type'=>type}}
    action['to']=to if to
    row[:title]='乙' if @problem==:stale
    move_row(row,action)
  end

  def command(id,title,states=[],children=[])
    {'role'=>'menuitem','name'=>title,'ref_id'=>"#{@epoch}:#{id}",'children'=>children,
     'available_actions'=>['Click'],'states'=>states.dup}
  end

  def snapshot
    @epoch+=1
    tree={'role'=>'window','children'=>[]}
    return tree if @depth==0
    visible=@depth==2 && @problem!=:stuck
    state=visible ? [] : ['offscreen']
    submenu=%w[归档 删除 工具箱].map{|title|command(title,title,state)}
    submenu[0]['states']<<'disabled' if @problem==:disabled
    submenu[0]['available_actions']=[] if @problem==:no_click
    submenu[0]['ref_id']="#{@epoch}:archive" if @problem==:dup_ref
    submenu.shift if @problem==:absent
    submenu << command('dup','归档',state) if @problem==:multiple
    submenu.reverse! if visible && @problem==:changed
    if @from.start_with?('custom:') || @problem==:foreign
      title=@problem==:source_changed ? '其他' : '工作'
      submenu.unshift(command('checked',"✓ #{title}",state+['selected']))
      submenu << command('remove',"从“#{title}”中移除",state) unless @problem==:no_remove
    end
    submenu << command('sep',nil,state+['disabled'])
    submenu << command('add','新建分区…',state)
    parent={'role'=>'menu','name'=>'移至分区','states'=>state,'children'=>submenu}
    parent['name']='其他' if @problem==:bad_parent
    pin=@from=='pinned' ? '取消置顶' : '置顶'
    pin+='项目' if @type=='project' || @problem==:bad_pin
    selected=visible && @problem!=:unselected
    entries=[command('pin',pin),command('open','移至分区',selected ? ['selected'] : [],[parent]),
             command('archive','归档'),command('delete','删除')]
    entries << command('dup_parent','移至分区') if @problem==:dup_parent
    tree['children'] << {'role'=>'menu','children'=>entries.map{|n|{'role'=>'group','children'=>[n]}}}
    tree['children'] << {'role'=>'menu','children'=>[command('other','其他')]} if @problem==:other
    tree
  end

  def desktop(cmd,*args)
    case cmd
    when 'right-click'
      raise unless args==['row'] && @depth==0
      @events << 'menu'
      @depth=1
    when 'click'
      epoch,id=args.first.split(':')
      raise 'stale or dangerous command' if epoch!=@epoch.to_s || %w[archive delete checked add].include?(id)
      @events << id
      if id=='open'
        raise unless @depth==1
        @depth=2
      else
        raise unless @depth==(id=='pin' ? 1 : 2)
        raise Failure if @problem==:interrupted
        @depth=0
      end
    when 'press'
      raise unless args==%w[--app ChatGPT --window-id w-main --headed escape] && @depth>0
      @events << 'escape'
      @depth-=1
    else
      raise "Unexpected #{cmd}"
    end
  end
end

%w[thread project].each do |type|
  natural=type=='project' ? 'threads' : 'chats'
  [[natural,'pinned',['pin']],['pinned',nil,['pin']],['custom:工作','pinned',['pin']],
   ['pinned','custom:归档',%w[open 归档]],[natural,'custom:删除',%w[open 删除]],
   ['custom:工作','custom:工具箱',%w[open 工具箱]],['custom:工作',nil,%w[open remove]]].each do |from,to,expected|
    f=MoveFixture.new
    f.run(from,to,type)
    raise "wrong command #{f.events}" unless f.events==['menu']+expected
  end
end

%w[stale bad_parent dup_parent multiple bad_pin dup_ref disabled no_click absent changed source_changed foreign
   no_remove other stuck interrupted new invalid unselected].each do |problem|
  f=MoveFixture.new(problem.to_sym)
  from=problem=='foreign' ? 'pinned' : 'custom:工作'
  to=case problem
     when 'new' then 'custom:新建分区…'
     when 'invalid' then 'chats'
     else 'custom:归档'
     end
  begin
    f.run(from,to)
    raise "accepted unsafe command: #{problem}"
  rescue SidebarCheck::Failure
    raise 'unexpected side effect' unless (f.events-%w[menu open escape]).empty? ||
      (problem=='interrupted' && f.events==%w[menu open 归档 escape escape])
    raise 'submenu not dismissed' if f.events.include?('open') && f.events.last(2)!=%w[escape escape]
  end
end
puts 'PASS: 14 thread/project routes and 19 unsafe menus, including nested 归档/删除 vs main commands'

class SlowMenu < MoveFixture
  def snapshot
    tree=super
    if @depth==2 && !@seen
      @seen=true
      flatten(tree).find{|n|n['name']=='从“工作”中移除'}['states']=['offscreen']
    end
    tree
  end
end
m=SlowMenu.new
m.run('custom:工作',nil)
raise unless m.events==%w[menu open remove]
puts 'PASS wait for final menu item without sending the move twice'
