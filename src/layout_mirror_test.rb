# frozen_string_literal: true
require_relative 'layout_mirror'
require_relative 'layout_plan_test'

# Emulate only the boundary between the executor and native UI.
class ReplayMirror < LayoutMirror
  attr_reader :events,:view
  def prepare; @window="mock";end
  def initialize(view,ignore=nil)
    super()
    @view=view
    @events=[]
    @ignore=ignore
  end
  def sleep(_);end
  def capture_layout;@view;end
  def apply(action)
    @stage=action['kind']
    @events<<@stage
    @view=replay(@view,[action]) unless @ignore==@stage
  end
  def restore_states(values)
    values.each do |key,open|
      next unless @view['order'].include?(key)
      @view=replay(@view,[{'kind'=>'disclosure','section'=>key,'open'=>open}])
    end
  end
end

a,b,c,d= %w[A B C D].map{|n|row(n)}
p1=row('P','project')
s=fixture([a,b],{'任务'=>[c,p1],'空'=>[],'工具'=>[d],'存档'=>[]})
t=fixture([d,a],{'⭐ 任务'=>[b,c],'工具'=>[],'存档'=>[p1]})
s['sections'][2]['open']=false
s['order']=%w[pinned custom:任务 threads chats custom:工具 custom:空 custom:存档]
[ [s,t],[t,s] ].each do |source,target|
  runner=ReplayMirror.new(target)
  raise if diff(source,target).empty?
  checks=0
  runner.mirror(source,target){checks+=1}
  raise unless diff(source,runner.view).empty? && checks==runner.events.size+2
  puts "PASS #{target['sections'].size} -> #{source['sections'].size} sections, verified membership and order"
end
begin
  runner=ReplayMirror.new(t)
  runner.mirror(s,t){raise 'account changed'}
  raise 'should stop'
rescue RuntimeError=>e
  raise unless e.message=='account changed' && runner.events.empty?
end
begin
  runner=ReplayMirror.new(fixture)
  runner.mirror(s,fixture){}
  raise 'should stop'
rescue LayoutMirror::Missing
  raise unless runner.events.empty?
end
begin
  runner=ReplayMirror.new(t,'order_sections')
  runner.mirror(s,t){}
  raise 'silent failure'
rescue SidebarCheck::Failure
  raise unless runner.stage=='verify'
end
puts 'PASS account changed, missing item, ignored reorder must fail'

class BoundMirror < LayoutMirror
  attr_reader :seen
  def initialize(layout)
    super()
    @layout=layout
    @seen=[]
  end
  def prepare; @window='main';end
  def sleep(_);end
  def idle_parts
    raise 'unbound target window' unless @window=='main'
    @layout['order'].to_h{|k|[k,{open:states(@layout)[k]}]}
  end
  def set_open(k,goal)
    @seen<<[k,goal]
    @layout=replay(@layout,[{'kind'=>'disclosure','section'=>k,'open'=>goal}])
    idle_parts
  end
  def capture_layout;@layout;end
end
target=fixture([a],{'F'=>[]})
source=JSON.parse(JSON.generate(target))
source['sections'].first['open']=false
check=BoundMirror.new(target)
check.mirror(source,target){}
raise unless check.seen==[['custom:F',false]]
puts 'PASS target bound before first disclosure'

class NoMovement < LayoutMirror
  def sleep(_); end
  def idle_parts; {'pinned'=>{open:true}}; end
  def isolate(_);idle_parts;end
  def with_full_page(_,parts);yield parts;end
  def layout_rows(*);[{type:'thread',title:'A',button:{}}];end
  def move_row(*);end
end
begin
  NoMovement.new.transfer({'item'=>a,'kind'=>'move','from'=>'pinned','to'=>'custom:F'})
  raise 'ignored move accepted'
rescue SidebarCheck::Failure=>e
  raise unless e.message.include?('原位')
end
puts 'PASS ignored move rejected'

class DelayedClose < NoMovement
  attr_reader :sent
  def move_row(*); @sent=(@sent||0)+1; @busy=true;end
  def idle_parts; LayoutMirror.instance_method(:idle_parts).bind(self).call;end
  def snapshot
    busy=@busy
    @busy=false
    {'role'=>busy ? 'menu' : 'window'}
  end
  def navigation(*);[];end
  def layout_parts(*);{'pinned'=>{open:true}};end
  def layout_items(*);[];end
end
late=DelayedClose.new
late.transfer({'item'=>a,'kind'=>'move','from'=>'pinned','to'=>'custom:F'})
raise unless late.sent==1
puts 'PASS delayed native menu close, no repeated move'
