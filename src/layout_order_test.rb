# frozen_string_literal: true
require_relative 'layout_order'

class OrderFixture < LayoutCapture
  include LayoutOrder
  attr_reader :sections,:items,:opened,:drags,:scrolled
  def initialize(problem=nil)
    super()
    @problem=problem
    @window='w-test'
    @sections=%w[pinned custom:工具箱 threads chats]
    @items=[['thread','甲'],['project','甲'],['thread','乙'],['thread','丙']]
    @opened=@sections.to_h{|k|[k,k=='custom:工具箱' || k=='chats']}
    @drags=0
    @counter=0
  end

  def sleep(_); end

  def set_open(key,goal)
    @opened[key]=goal
    layout_parts(snapshot)
  end

  def bounds(x=10,y=10,w=240,h=640)
    {'x'=>x,'y'=>y,'width'=>w,'height'=>h}
  end

  def node(role,name,children=[])
    {'role'=>role,'name'=>name,'children'=>children}
  end

  def button(name,children=[],expanded=false)
    id="@s#{@counter}:e#{@buttons.size}"
    y=40+32*@buttons.size
    b=node('button',name,children).merge('ref_id'=>id,'states'=>expanded ? ['expanded'] : [],
                                        'bounds'=>bounds(20,y,150,24))
    @buttons[id]=b
    b
  end

  def snapshot
    @counter+=1
    @buttons={}
    @items=@old if @problem==:rollback && @revert==@counter
    @items.reverse! if @problem==:stale && @counter==4
    list=[]
    @sections.each do |key|
      title=key=='custom:工具箱' ? '工具箱' : SYSTEM_NAMES[key].first
      list << node('heading',title,[button(title,[],@opened[key])])
      if key=='custom:工具箱'
        list << node('combobox','工具箱 的选项')
        list << node('button','在 工具箱 中创建新聊天')
      end
      next unless key=='pinned' && @opened[key]
      rows=@items.map do |type,label|
        b=button(label,type=='project' ? [node('combobox','项目选项')] : [])
        b['bounds']['y']=690 if @problem==:clipped || (@problem==:scroll && !@scrolled)
        b['bounds']['y']=74 if @problem==:overlap
        b['bounds']['y']+=@counter%2 if @problem==:moving
        b['states'] << 'disabled' if @problem==:disabled
        node('group',nil,[b])
      end
      list << node('list',nil,rows)
    end
    nav=node('navigation','聊天历史记录',list).merge('bounds'=>bounds)
    children=[nav]
    children << node('dialog','弹窗') if @problem==:popup
    children << node('button','覆盖').merge('bounds'=>bounds) if @problem==:overlay
    node('window','ChatGPT',children)
  end

  def desktop(cmd,*args)
    case cmd
    when 'list-windows'
      window={'id'=>@window,'is_focused'=>@problem!=:focus,'visible'=>true,'accessible'=>true,
              'minimized'=>false,'bounds'=>bounds(0,0,900,670)}
      return [window.merge('is_focused'=>false,'id'=>'other'),window] if @problem==:covered
      [window]
    when 'scroll-to'
      raise unless @buttons.key?(args.first) && args.last=='--headed'
      @scrolled=true
    when 'wait'
      raise unless @buttons.key?(args[1]) && args.include?('actionable')
      raise Failure if @problem==:wait
    when 'drag'
      raise unless args.first=='--from' && args.include?('--headed')
      src=@buttons.fetch(args[1])
      xy=args[2].match(/\A--to-xy=95,(\d+)\z/)
      y=Integer(xy[1])
      dest=@buttons.values.find{|b|(y-b['bounds']['y']).between?(0,23)}
      raise unless dest && dest!=src
      raise unless y-dest['bounds']['y']==(src['bounds']['y']<y ? 18 : 6)
      @drags+=1
      return if @problem==:stuck
      if @opened['pinned']
        rows=@buttons.values[1,@items.size]
        target=@items
        @old=@items.dup
        @revert=@counter+2
      else
        rows=@buttons.values
        target=@sections
      end
      from=rows.index(src)
      to=rows.index(dest)
      target.insert(to,target.delete_at(from))
      target.rotate! if @problem==:wrong
    else
      raise "Unexpected #{cmd}"
    end
  end
end

def as_items(rows)
  rows.map{|type,title|{'type'=>type,'title'=>title}}
end

def expect_failure(fixture,drags=0)
  yield
  raise 'unsafe order was accepted'
rescue SidebarCheck::Failure
  raise 'unexpected drag or blind retry' unless fixture.drags==drags
end

original=OrderFixture.new
original.items.permutation.each do |order|
  f=OrderFixture.new
  f.order_items('pinned',as_items(order))
  raise unless f.opened==original.opened && f.items==order && f.drags<=3
  raise if order==original.items && f.drags!=0
end
original.sections.permutation.each do |order|
  f=OrderFixture.new
  f.order_sections(order)
  raise unless f.opened==original.opened && f.sections==order && f.drags<=3
end
f=OrderFixture.new
f.order_sections(%w[custom:工具箱 pinned chats])
raise unless f.sections==%w[custom:工具箱 pinned threads chats] && f.opened==original.opened
goal=as_items(original.items.reverse)
f=OrderFixture.new(:scroll)
f.order_items('pinned',goal)
raise unless f.scrolled && f.items==original.items.reverse
%w[clipped disabled stale overlap wait moving popup covered overlay focus stuck wrong rollback].each do |problem|
  f=OrderFixture.new(problem.to_sym)
  expect_failure(f,{"stuck"=>2,"wrong"=>1,"rollback"=>1}.fetch(problem,0)){f.order_items('pinned',goal)}
end
f=OrderFixture.new
expect_failure(f){f.order_sections(%w[chats pinned threads])}
expect_failure(f){f.order_items('pinned',goal.drop(1))}
expect_failure(f){f.order_items('threads',goal)}
f.items << f.items.first.dup
expect_failure(f){f.order_items('pinned',as_items(f.items))}
puts 'PASS: all 48 item/heading permutations, hidden system section, disclosure restoration, guarded scroll and 17 unsafe cases'

class MissedDrag < OrderFixture
  def order_drag(*args)
    @attempts=(@attempts||0)+1
    return if @attempts==1
    super
  end
end
miss=MissedDrag.new
miss.order_items('pinned',goal)
raise unless miss.items==original.items.reverse
puts 'PASS a missed drag recovered after stable unchanged reads'
