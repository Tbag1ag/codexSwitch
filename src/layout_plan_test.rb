# frozen_string_literal: true
require_relative 'layout_plan'
require 'json'

def assert(value, msg)
  raise msg unless value
end

def rejected(type)
  yield
  raise 'expected rejection'
rescue LayoutPlan::Error => e
  raise unless e.is_a?(type)
end

def row(title, type='thread')
  {'type'=>type, 'title'=>title}
end

def fixture(pins=[], groups={}, projects=[], recent=[])
  custom = groups.map { |name,items| {'name'=>name, 'open'=>true, 'items'=>items} }
  {'order'=>['pinned']+groups.keys.map{|name|"custom:#{name}"}+%w[threads chats],
   'sections'=>custom, 'pinned'=>{'open'=>true,'items'=>pins},
   'threads'=>{'open'=>true,'items'=>projects},'chats'=>{'open'=>true,'items'=>recent}}
end

def diff(a,b)
  original = JSON.generate([a,b])
  planner = LayoutPlan.new(a,b)
  actions = planner.actions
  assert(actions == planner.actions && JSON.generate([a,b]) == original, 'input mutated')
  assert(actions == JSON.parse(JSON.generate(actions)),'all keys must be strings')
  actions
end

# Simulate a host inserting each row at the start and each new section at the end.
def replay(snapshot, actions)
  s=JSON.parse(JSON.generate(snapshot))
  get = lambda do |k|
    k.start_with?('custom:') ? s['sections'].find{|g|g['name']==k.sub(/\Acustom:/,'')} : s.fetch(k)
  end
  actions.each do |a|
    case a['kind']
    when 'rename'
      get.call('custom:'+a['from'])['name']=a['to']
      s['order'].map!{|k|k=='custom:'+a['from'] ? 'custom:'+a['to'] : k}
    when 'create'
      s['sections'] << {'name'=>a['name'],'open'=>false,'items'=>[]}
      s['order'] << 'custom:'+a['name']
    when 'unassign','move'
      original = get.call(a['from'])['items']
      raise 'missing before move' unless original.delete(a['item'])
      key=a['to'] || (a['item']['type']=='project' ? 'threads' : 'chats')
      get.call(key)['items'].unshift(a['item'])
    when 'order_items'
      group=get.call(a['section'])
      raise 'incomplete reorder' unless (a['items']-group['items']).empty? && (group['items']-a['items']).empty?
      group['items']=a['items'].dup
    when 'delete_empty'
      group = get.call('custom:'+a['name'])
      raise 'nonempty removal' unless group['items'].empty?
      s['sections'].delete(group)
      s['order'].delete('custom:'+a['name'])
    when 'order_sections'
      raise 'section missing' unless s['order'].sort==a['order'].sort
      s['order']=a['order']
    when 'disclosure'
      get.call(a['section'])['open']=a['open']
    else raise "cannot apply #{a['kind']}"
    end
  end
  s
end

items=(1..12).map{|i|row("对话#{i}")}
grouped=items.slice(3,4)
old=fixture(items.take(11),{'分区甲'=>[]})
fresh=fixture(items.take(11)-grouped,{'📚 分区甲'=>grouped})
[ [old,fresh],[fresh,old] ].each do |a,b|
  plan=diff(a,b)
  assert(plan.count{|op|op['kind']=='move'}==4,'missing four conflicts')
  assert(plan.first['kind']=='rename','emoji rename')
  assert(diff(a,replay(b,plan)).empty?,'round-trip failed')
end
puts 'OK both directions of 11 pins vs 7 pins + 4 grouped'

project=row('工程甲','project')
other=row('工程乙','project')
one=fixture([items[3]],{'🌿 A'=>[items[1],project,items[0]],'空'=>[]},[other],[items[2]])
one['order']=%w[pinned threads]+['custom:空','chats','custom:🌿 A']
one['chats']['open']=false
one['pinned']['open']=false
two=fixture([items[0],items[1]],{'A'=>[other,items[3]],'旧区'=>[items[2],items[5]]},[project])
plan=diff(one,two)
kinds=plan.map{|a|a['kind']}
assert((%w[rename create move unassign order_items order_sections disclosure delete_empty]-kinds).empty?,'operation coverage')
assert(kinds.rindex('unassign')<kinds.index('delete_empty'),'removal order')
assert(plan.none?{|a|a['kind']=='order_items' && %w[threads chats].include?(a['section'])},'manual recents sort')
assert(diff(one,replay(two,plan)).empty?,'mixed layout failed')
assert(diff(one,one).empty?,'idempotence')
assert(diff(fixture([],{},[],items),fixture([],{},[],items.reverse)).empty?,'recents ignored')
assert(diff(fixture([items.first]),fixture).first=={'kind'=>'missing','item'=>items.first,'to'=>'pinned'},'unavailable pin')
assert(diff(fixture([],{'x'=>[project]}),fixture).first['kind']=='missing','unavailable project')
assert(diff(fixture([row('同名')]),fixture([],{},[row('同名','project')],[row('同名')])).first['from']=='chats','type collision')
rejected(LayoutPlan::Ambiguous) { diff(fixture([items.first]),fixture([],{},[],[items.first,items.first])) }
rejected(LayoutPlan::Ambiguous) { diff(fixture([items.first,items.first]),fixture) }
rejected(LayoutPlan::Ambiguous) { diff(fixture([],{'A'=>[]}),fixture([],{'📥 A'=>[],'🍂A'=>[]})) }
rejected(LayoutPlan::Invalid) { diff(fixture,fixture.merge('pinned'=>nil)) }
rejected(LayoutPlan::Invalid) { diff(fixture,fixture.merge('order'=>%w[chats])) }
rejected(LayoutPlan::Invalid) { diff(fixture,fixture([],{},[items.first])) }
puts 'OK mixed order, extra, empty, visibility, missing, invalid and ambiguous'

rng=Random.new(4709)
100.times do
  source,target=2.times.map do
    labels=%w[A B C D].shuffle(random:rng).take(rng.rand(0..4))
    buckets=Array.new(labels.length+2){[]}
    (items+[project,other]).shuffle(random:rng).each{|it|buckets.sample(random:rng)<<it}
    loose=buckets.pop
    pinned=buckets.shift
    layout=fixture(pinned,labels.zip(buckets).to_h,loose.select{|i|i['type']=='project'},loose.select{|i|i['type']=='thread'})
    layout['order'].shuffle!(random:rng)
    (layout['sections']+layout.values_at('pinned','threads','chats')).each{|group|group['open']=rng.rand(2)==1}
    layout
  end
  assert(diff(source,replay(target,diff(source,target))).empty?,'randomized replay')
end
puts 'OK 100 deterministic randomized full-layout replays'

f=fixture
g=fixture
g['order'].delete('threads')
g['threads']['open']=false
g['order']<<'agents'
g['agents']={'open'=>true,'items'=>[row('agent1'),row('agent2')]}
assert(diff(f,g).empty? && diff(g,f).empty?,'omitted empty system sections')
f['pinned']['items'] << row('新加入')
f['order'].delete('pinned')
rejected(LayoutPlan::Invalid){diff(f,g)}
puts 'OK hidden builtins and optional agents'
