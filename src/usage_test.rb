# frozen_string_literal: true
require_relative 'usage'

class FixtureUsage < SystemUsage
  attr_accessor :before, :after, :data
  def initialize
    @before = [
      {'email'=>'other@example.invalid','id'=>'99999999-0000-0000-0000-000000000009','isSystemAccount'=>false},
      {'email'=>'CURRENT@example.invalid','id'=>'11111111-0000-0000-0000-000000000001','isSystemAccount'=>true}
    ]
    @after = nil
    @data = [{'provider'=>'codex','source'=>'oauth','usage'=>{
      'accountEmail'=>'current@example.invalid',
      'identity'=>{'accountEmail'=>'current@example.invalid'},
      'updatedAt'=>Time.now.utc.iso8601,
      'planObservation'=>{'rawPlan'=>'prolite'},
      'secondary'=>{'usedPercent'=>9,'windowMinutes'=>10080,'resetsAt'=>'2027-01-08T01:47:00Z'}
    }}]
    @calls = 0
  end
  def query(*args)
    @calls+=1
    case @calls
    when 1,3
      raise 'unexpected account query' unless args==%w[codex-accounts list --json]
      @calls==1 ? @before : (@after || @before)
    when 2
      raise 'only OAuth usage allowed' unless args==%w[usage --provider codex --source oauth --json --no-credits]
      @data
    else raise 'unexpected operation'
    end
  end
  def usage
    @data.first['usage']
  end
end

def rejects(name)
  f=FixtureUsage.new
  yield f
  begin
    f.read
    raise "not rejected: #{name}"
  rescue SystemUsage::Unavailable=>e
    raise 'private details exposed' if e.message.include?('@') || e.message.include?('0000-')
    puts "OK #{name}"
  end
end
f=FixtureUsage.new
r=f.read
raise 'account' unless r[:id]==f.before.last['id']
raise 'weekly' unless r[:plan]=='Pro Lite' && r[:windows]==[{used:9, minutes:10080, reset:1799372820}]
raise 'private' if JSON.generate(r).include?('@')
puts 'OK only weekly'
f=FixtureUsage.new
f.usage['primary']={'usedPercent'=>1.25,'windowMinutes'=>300}
r=f.read
raise 'two windows' unless r[:windows].map{|row|row[:minutes]}==[300,10080] && r[:windows].first=={used:1.25,minutes:300,reset:nil}
puts 'OK two windows'
f=FixtureUsage.new
f.usage['secondary']['usedPercent']=0
raise 'zero' unless f.read[:windows].first[:used]==0
puts 'OK zero'
rejects('mid-query switch'){|f|f.after=f.before.map{|a|a.merge('isSystemAccount'=>!a['isSystemAccount'])}}
rejects('double active'){|f|f.before.first['isSystemAccount']=true}
rejects('no active'){|f|f.before.last['isSystemAccount']=false}
rejects('duplicate email'){|f|f.before.first['email']=f.before.last['email'].downcase}
rejects('duplicate id'){|f|f.before.first['id']=f.before.last['id']}
rejects('foreign account'){|f|f.usage['accountEmail']=f.usage['identity']['accountEmail']=f.before.first['email']}
rejects('identity conflict'){|f|f.usage['identity']['accountEmail']=f.before.first['email']}
rejects('identity absent'){|f|f.usage.delete('identity'); f.usage.delete('accountEmail')}
rejects('wrong source'){|f|f.data.first['source']='web'}
rejects('no quota'){|f|f.usage.delete('secondary')}
rejects('stale'){|f|f.usage['updatedAt']=(Time.now-3600).utc.iso8601}
rejects('invalid percent'){|f|f.usage['secondary']['usedPercent']=101}
rejects('ambiguous windows'){|f|f.usage['primary']=f.usage['secondary']}
rejects('ambiguous rows'){|f|f.data<<f.data.first}
