# frozen_string_literal: true
require 'tmpdir'
require_relative 'sync'

class SyncFixture
  attr_accessor :view,:problem
  attr_reader :writes,:reads
  def initialize(view)
    @view=view
    @reads=@writes=0
  end
  def prepare;end
  def idle_parts
    @reads+=1
    raise LayoutCapture::Pending,'PRIVATE' if problem==:pending || (problem==:delay && reads==2)
    raise SidebarCheck::Permission,'PRIVATE' if problem==:permission
    {'pinned'=>{}}
  end
  def frame_states(_);[true];end
  def read_visible(_);[];end
  def capture_layout;JSON.parse(JSON.generate(view));end
  def mirror(source,target)
    yield
    @writes+=1
    raise SidebarCheck::Failure,'PRIVATE' if problem==:failed
    @view=source
    yield
    true
  end
end
class FastSync < SidebarSync
  def sleep(_);end
end

def fixture(items,recent=[],extra=false)
  sections=[{'name'=>'Test','items'=>items,'open'=>true}]
  sections << {'name'=>'Other','items'=>[],'open'=>true} if extra
  {'pinned'=>{'items'=>[],'open'=>false},'threads'=>{'items'=>[],'open'=>false},
   'chats'=>{'items'=>recent,'open'=>true},'sections'=>sections,
   'order'=>%w[pinned chats]+sections.map{|group|"custom:#{group['name']}"}}
end

def reject
  yield
  raise 'unsafe operation accepted'
rescue SidebarSync::Error=>e
  raise 'unsafe diagnostic' if e.message.include?('PRIVATE') || e.message.include?('/')
end

def sql(path,query)
  _,_,status=Open3.capture3('/usr/bin/sqlite3','-init','/dev/null',path,query)
  raise 'fixture database setup failed' unless status.success?
end

Dir.mktmpdir do |temp|
  db=File.join(temp,'fixture.sqlite')
  backups=File.join(temp,'layouts')
  sql(db,<<~SQL)
    CREATE TABLE threads(id TEXT,name TEXT,archived INTEGER,project_id TEXT);
    CREATE TABLE projects(id TEXT,name TEXT);
    INSERT INTO projects VALUES('p','Project');
    INSERT INTO threads VALUES('1','PRIVATE',0,NULL),('2','Loose',0,NULL),('3','Archived',1,NULL),
      ('4','Nested',0,'p'),('5','Twin',0,NULL),('6',' Twin ',0,NULL);
  SQL
  chat={'type'=>'thread','title'=>'PRIVATE'}
  loose={'type'=>'thread','title'=>'Loose'}
  project={'type'=>'project','title'=>'Project'}
  source=fixture([chat,project],[loose])
  target=fixture([project,loose],[chat])
  reader=SyncFixture.new(source)
  sync=FastSync.new(reader:reader,database:db,backups:backups)
  ticket=sync.capture_source
  reader.view=target
  reader.problem=:delay
  raise unless sync.apply(ticket){true} && reader.writes==1 && reader.reads>=4
  reject{sync.apply(ticket){true}}
  files=Dir[File.join(backups,'*.json')]
  raise unless files.size==2 && files.all?{|file|(File.stat(file).mode & 0777)==0600}
  raise unless (File.stat(backups).mode & 0777)==0700
  puts 'PASS delayed target, safe unassign, single-use request and private backups'

  reader.problem=nil
  [[],[chat,chat],[chat.merge('id'=>'other')],[project.merge('id'=>'other')]].each do |items|
    reader.view=fixture(items)
    reject{sync.capture_source}
  end
  %w[Archived Nested Unknown Twin].each do |name|
    reader.view=fixture([chat.merge('title'=>name)])
    reject{sync.capture_source}
  end
  puts 'PASS empty source, archived, nested, missing, duplicate and wrong ID'

  [:swapped,:extra,:section,:changed,:pending,:permission,:failed].each do |fault|
    reader.view=fault==:extra ? fixture([chat,project]) : source
    reader.problem=nil
    ticket=sync.capture_source
    sql(db,"UPDATE threads SET id='new' WHERE name='PRIVATE'") if fault==:swapped
    reader.view=fault==:section ? fixture([chat,project],[loose],true) : target
    reader.problem=fault
    was=reader.writes
    reject{sync.apply(ticket){fault!=:changed}}
    raise fault.to_s unless reader.writes==was+(fault==:failed ? 1 : 0)
    sql(db,"UPDATE threads SET id='1' WHERE name='PRIVATE'") if fault==:swapped
  end
  puts 'PASS ID changed, missing source row, section removal, account guard, timeout, permission, no write retry'
end
