# frozen_string_literal: true
require_relative 'engine'
require 'tmpdir'

# No subprocesses, network access, app control, CLI or live accounts in tests.
class MockSwitch < Switcher
  FIRST = '11111111-1111-1111-1111-111111111111'
  SECOND = '22222222-2222-2222-2222-222222222222'
  attr_reader :events
  def initialize(fault=nil)
    @events=[]
    @fault=fault
    @selected=FIRST
    @process=['123',CANDIDATES.last] unless fault==:closed
  end

  def run(*);raise 'external process forbidden';end
  def sleep(_);end
  def lock;yield;end
  def accounts
    list=[{'id'=>FIRST,'email'=>'first@example.invalid','isSystemAccount'=>@selected==FIRST},
          {'id'=>SECOND,'email'=>'second@example.invalid','isSystemAccount'=>@selected==SECOND}]
    list.reverse_each{|a|a['isSystemAccount']=!a['isSystemAccount']} if @fault==:changed && @events.last==:quit
    list.shift if @fault==:lost && @selected==SECOND
    list.first['isSystemAccount']=false if @fault==:none
    list.last['isSystemAccount']=true if @fault==:many
    list
  end
  def client?(path)
    @fault!=:invalid && CANDIDATES.include?(path)
  end
  def proxy
    @events<<:proxy
    raise SwitchError if @fault==:offline
    ['route']
  end
  def running
    return ['456',CANDIDATES.first] if @fault==:reopened && @events.include?(:quit)
    return ['456',CANDIDATES.last] if @fault==:replaced && @events.include?(:proxy)
    @process
  end
  def quit(process)
    raise 'wrong instance' unless process==@process
    @events<<:quit
    raise SwitchError if @fault==:refused
    @process=nil
  end
  def promote(id)
    raise 'client still running' if running
    @events<<:promote
    raise SwitchError if @fault==:failed
    @selected=id unless @fault==:wrong
  end
  def open_app(path,route)
    raise 'wrong launch path' unless path==(@fault==:closed ? CANDIDATES.first : CANDIDATES.last)
    raise 'wrong route' unless route==['route']
    @events<<:open
    raise SwitchError if @fault==:restart
  end
end

{
  good:[0,%i[proxy quit promote open]], closed:[0,%i[proxy promote open]],
  invalid:[2,[]],none:[2,[]],many:[2,[]],offline:[2,[:proxy]],
  refused:[2,%i[proxy quit]],replaced:[2,[:proxy]],reopened:[2,%i[proxy quit]],
  changed:[2,%i[proxy quit open]],lost:[2,%i[proxy quit promote open]],
  wrong:[2,%i[proxy quit promote open]],failed:[2,%i[proxy quit promote open]],
  restart:[2,%i[proxy quit promote open]],cancel:[5,[:proxy]]
}.each do |fault,(code,events)|
  fake=MockSwitch.new(fault)
  result=begin
    fake.perform(MockSwitch::FIRST,MockSwitch::SECOND){fault!=:cancel}
  rescue SwitchError
    2
  end
  raise fault.to_s unless result==code && fake.events==events
end

args=['switch',MockSwitch::FIRST,MockSwitch::SECOND,'--no-sections']
[nil,"NO\n","SWITCH\n"].each do |input|
  read,write=IO.pipe
  write.write(input) if input
  write.close
  fake=MockSwitch.new
  expected=input=="SWITCH\n" ? 0 : 5
  raise 'pipe' unless fake.dispatch(args,read)==expected
  read.close
end
[args.take(3),args.take(3)+['--invalid'],['switch','bad',MockSwitch::SECOND,'--no-sections']].each do |bad|
  fake=MockSwitch.new
  begin
    fake.dispatch(bad,nil)
    raise 'bad flags'
  rescue SwitchError
    raise 'unexpected action' unless fake.events.empty?
  end
end

raise 'email leak' if JSON.generate(MockSwitch.new.display).include?('first@')
Dir.mktmpdir do |dir|
  plist=File.join(dir,'Contents/Info.plist')
  exe=File.join(dir,'Contents/MacOS/ChatGPT')
  FileUtils.mkdir_p(File.dirname(exe))
  File.write(plist,'')
  File.write(exe,'',perm:0700)
  fake=Switcher.new
  fake.define_singleton_method(:run) do |*cmd,**_|
    raise 'not a plist read' unless cmd.first=='/usr/bin/plutil' && cmd.last==plist
    [cmd[2]=='CFBundleIdentifier' ? 'com.openai.chat' : 'ChatGPT',0]
  end
  raise 'unrelated ChatGPT app accepted' if fake.client?(dir)
end
puts 'PASS switch, cancellation, relaunch, account guards, bundle mismatch and private output'

Dir.mktmpdir do |dir|
  tool=Switcher.new
  tool.define_singleton_method(:storage){dir}
  tool.lock do
    begin
      tool.lock{raise 'concurrent switch accepted'}
      raise 'second lock unexpectedly returned'
    rescue SwitchError
      raise 'lock permissions' unless (File.stat(File.join(dir,'switch.lock')).mode & 0777)==0600
    end
  end
  raise 'unexpected private files' unless Dir.children(dir)==['switch.lock']
end

probe=Switcher.new
responses=[["stopped\n",0],["123\t/Applications/Codex.app\n",0],['',1]]
probe.define_singleton_method(:run) do |*cmd,**_|
  raise 'unexpected process query' unless cmd==['/usr/bin/osascript',Switcher::SCRIPT,'status']
  responses.shift
end
raise if probe.running
raise unless probe.running==['123','/Applications/Codex.app']
begin
  probe.running
  raise 'ambiguous status accepted'
rescue SwitchError
  puts 'PASS isolated lock, no snapshots, and process response checks'
end

class WithSync < MockSwitch
  def sidebar;self;end
  def bind_client(pid);@bound=pid;end
  def capture_source
    raise unless @bound=='123'
    @events<<:capture
    raise SidebarSync::Error,'未读全' if @fault==:empty
    @ticket=Object.new
  end
  def open_app(path,route)
    super
    @process=['456',path]
  end
  def apply(ticket)
    raise unless @bound=='456' && @ticket.equal?(ticket) && yield
    @events<<:apply
    raise SidebarSync::Error,'无法核对' if @fault==:uncertain
  end
end
[:ok,:empty,:uncertain,:cancel].each do |fault|
  fake=WithSync.new(fault)
  result=begin
    fake.perform(MockSwitch::FIRST,MockSwitch::SECOND,keep:true){fault!=:cancel}
  rescue SwitchError=>error
    raise unless error.message.start_with?(fault==:empty ? '尚未切号' : '账号已切换')
    2
  end
  expected={ok:0,empty:2,uncertain:2,cancel:5}.fetch(fault)
  steps={empty:%i[proxy capture],cancel:[:proxy]}.fetch(fault,%i[proxy capture quit promote open apply])
  raise fault.to_s unless result==expected && fake.events==steps
end
puts 'PASS optional sync lifecycle and failure boundaries'

window=SidebarCheck.new(nil)
def window.desktop(cmd,*)
  return {'permissions'=>{'accessibility'=>{'state'=>'granted'}}} if cmd=='status'
  [{'visible'=>true,'accessible'=>true,'bounds'=>{'width'=>900},'pid'=>22,'id'=>'w-1'}]
end
window.bind_client(11)
begin
  window.prepare
  raise 'wrong process allowed'
rescue SidebarCheck::Failure
end
window.bind_client(22)
window.prepare
collision=MockSwitch.new
def collision.accounts
  super.zip(%w[ab000ef ab123ef]).map{|a,name|a.merge('email'=>name+'@example.invalid')}
end
labels=collision.display.map{|a|a[:label]}
raise unless labels.uniq.size==2 && !labels.join.match?(/000|123/)
puts 'PASS Codex process binding and masked account disambiguation'
