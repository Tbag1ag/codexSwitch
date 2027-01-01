# frozen_string_literal: true
require 'open3'
require 'json'
require 'fileutils'
require_relative 'backend'
require_relative 'sync'

class SwitchError < StandardError; end

class Switcher
  CLIENT_ID = 'com.openai.codex'
  CANDIDATES = ['/Applications/Codex.app', '/Applications/ChatGPT.app'].freeze
  SCRIPT = File.join(__dir__, 'quit.applescript')
  HOME_DIR = File.expand_path('~/Library/Application Support/codexSwitch')
  UUID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i
  DEFAULT_ENV = {'PATH'=>'/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin','LANG'=>'en_US.UTF-8'}.freeze

  def cli
    @cli ||= Backend.cli
  rescue Backend::Unavailable
    raise SwitchError, '无法使用 CodexBarCLI，请检查安装'
  end

  def run(*args, timeout: 40)
    Open3.popen3(DEFAULT_ENV,*args) do |input,out,err,wait|
      input.close
      read = Thread.new { out.read }
      drain = Thread.new { err.read }
      unless wait.join(timeout)
        # Never interrupt CodexBarCLI in the middle of an account write.
        if args[1,2] == %w[codex-accounts promote]
          wait.join
        else
          Process.kill('TERM',wait.pid) rescue nil
          wait.join(2) || (Process.kill('KILL',wait.pid) rescue nil)
          raise SwitchError, '操作超时，请检查当前账号'
        end
      end
      drain.join
      [read.value,wait.value.exitstatus]
    end
  rescue SystemCallError
    raise SwitchError, '无法运行所需组件，请检查安装'
  end

  def accounts
    text,code = run(cli,'codex-accounts','list','--json',timeout:12)
    raise SwitchError, '无法读取账号' unless code==0
    list = JSON.parse(text)
    valid = list.is_a?(Array) && list.all? do |a|
      a.is_a?(Hash) && a['id'].is_a?(String) && a['id'].match?(UUID) &&
        [true,false].include?(a['isSystemAccount']) && a['email'].is_a?(String) &&
        a['email'].match?(/\A[^@\s]+@[^@\s]+\z/)
    end
    raise SwitchError, '账号返回格式不符' unless valid
    raise SwitchError, '账号标识重复' unless list.map{|a|a['id'].downcase}.uniq.size==list.size
    list
  rescue JSON::ParserError
    raise SwitchError, '无法解析账号列表'
  end

  def display
    rows = accounts.map do |a|
      user,domain = a['email'].split('@',2)
      label = user[0,2]+'•••'+(user.size>4 ? user[-2,2] : '')+'@'+domain
      {id:a['id'],label:label,active:a['isSystemAccount']}
    end
    rows.group_by{|r|r[:label].downcase}.each_value do |group|
      next if group.one?
      group.sort_by{|r|r[:id]}.each_with_index{|r,i|r[:label]="##{i+1} · #{r[:label]}"}
    end
    rows
  end

  def pair(list,source,target)
    from = list.find{|a|a['id']==source}
    to = list.find{|a|a['id']==target}
    unless from && to && from!=to && from['isSystemAccount'] && list.count{|a|a['isSystemAccount']}==1
      raise SwitchError, '账号已变化，请刷新后重试'
    end
    [from,to].map{|a|[a.fetch('id'),a.fetch('email').downcase]}
  end

  def proxy
    output,status=run('/usr/sbin/scutil','--proxy',timeout:5)
    raise SwitchError,'无法核对系统代理' unless status==0
    props=output.scan(/^\s*(HTTPSEnable|HTTPSProxy|HTTPSPort)\s*:\s*(\S+)/).to_h
    args=[]
    if props['HTTPSEnable']=='1'
      host=props['HTTPSProxy']
      port=props['HTTPSPort'].to_i
      raise SwitchError,'系统代理不是本机地址，未自动更改路由' unless ['127.0.0.1','localhost'].include?(host) && port.between?(1,65535)
      url="http://#{host}:#{port}"
      bypass='localhost,127.0.0.1,::1,*.local'
      args=['--env','NODE_USE_ENV_PROXY=1','--env',"HTTPS_PROXY=#{url}",'--env',"https_proxy=#{url}",'--env',"NO_PROXY=#{bypass}",'--env',"no_proxy=#{bypass}"]
    end
    route=args.empty? ? ['--noproxy','*'] : ['--proxy',url,'--noproxy','']
    response,rc=run('/usr/bin/curl','-q',*route,'-sS','-I','--max-time','8','-o','/dev/null','-w','%{http_code}','https://codex-cloud-backend.chatgpt.com/',timeout:11)
    raise SwitchError,'云端网络预检失败，保留当前账号' unless rc==0 && ['401','200'].include?(response)
    args
  end

  def running
    raw,status = run('/usr/bin/osascript',SCRIPT,'status',timeout:6)
    raise SwitchError, '无法确定唯一的 Codex 实例，请检查客户端' unless status==0
    return nil if raw.chomp=='stopped'
    pid,path = raw.chomp.split("\t",2)
    unless pid && pid.match?(/\A[1-9]\d*\z/) && path && path.match?(%r{\A/[^\r\n\t]+\.app\z})
      raise SwitchError, '无法确认 Codex 进程'
    end
    [pid,path]
  end

  def client?(path)
    plist = File.join(path,'Contents/Info.plist')
    return false unless File.file?(plist)
    id,rc = run('/usr/bin/plutil','-extract','CFBundleIdentifier','raw',plist,timeout:5)
    return false unless rc==0 && id.chomp==CLIENT_ID
    exe,rc = run('/usr/bin/plutil','-extract','CFBundleExecutable','raw',plist,timeout:5)
    rc==0 && %w[ChatGPT Codex].include?(exe.chomp) &&
      File.executable?(File.join(path,'Contents/MacOS',exe.chomp))
  end

  def application(process)
    path = process ? process.last : CANDIDATES.find{|candidate| client?(candidate)}
    raise SwitchError, '无法确认 Codex 客户端，请检查安装' unless path && client?(path)
    path
  end

  def quit(process)
    _,rc = run('/usr/bin/osascript',SCRIPT,'quit',*process,timeout:72)
    raise SwitchError, '未确认 Codex 正常退出，已取消切换' unless rc==0
  end

  def open_app(path,route)
    raise SwitchError, '客户端已变化，请手动检查账号并启动 Codex' unless client?(path)
    _,rc = run('/usr/bin/open',*route,path,timeout:15)
    raise SwitchError, '无法重新启动 Codex，请手动检查账号' unless rc==0
    12.times do
      sleep 0.5
      active = running
      next unless active
      return if active.last==path
      break
    end
    raise SwitchError, '未确认原 Codex 客户端已启动，请手动检查账号'
  end

  def promote(target)
    _,rc = run(cli,'codex-accounts','promote',target,'--json')
    raise SwitchError, '切号未确认，请刷新检查当前账号' unless rc==0
  end

  def verify_accounts(before)
    previous,selected = before
    fresh = accounts
    active = fresh.select{|a|a['isSystemAccount']}
    unless active.size==1 && [active.first['id'],active.first['email'].downcase]==selected
      raise SwitchError, '未确认目标账号，请刷新检查'
    end
    inactive = fresh.select{|a|!a['isSystemAccount'] && a['email'].downcase==previous.last}
    unless inactive.one? || inactive.any?{|a|a['id']==previous.first}
      raise SwitchError, '已切换，但未确认原账号保留'
    end
  end

  def sidebar
    SidebarSync.new
  end

  def perform(source,target,keep:false)
    before = pair(accounts,source,target)
    process = running
    path = application(process)
    route = proxy
    # The menu owns the five-second countdown. No quit or account change
    # is allowed unless the original pipe explicitly confirms the request.
    return 5 unless block_given? && yield
    raise SwitchError, '账号已变化，请刷新后重试' unless pair(accounts,source,target)==before
    raise SwitchError, '客户端已变化，已取消切换' unless running==process && client?(path)
    if keep
      raise SwitchError, '请先打开 Codex 侧栏，尚未切号' unless process
      sync = sidebar
      sync.bind_client(process.first)
      ticket = sync.capture_source
      unless pair(accounts,source,target)==before && running==process && client?(path)
        raise SwitchError, '读取分区时账号或窗口发生变化，未切号'
      end
    end
    quit(process) if process
    attempted = false
    begin
      raise SwitchError, '账号已变化，已停止' unless pair(accounts,source,target)==before
      raise SwitchError, '客户端仍在运行，已取消切换' if running
      attempted = true
      promote(target)
      verify_accounts(before)
    ensure
      if process || attempted
        if running
          raise SwitchError, '检测到客户端被重新打开，请确认当前账号'
        end
        open_app(path,route)
      end
    end
    if keep
      begin
        active = running
        raise SidebarSync::Error, '未确认 Codex 窗口' unless active && active.last==path
        sync.bind_client(active.first)
        sync.apply(ticket) do
          verify_accounts(before)
          running==active
        end
      rescue SidebarSync::Error,SwitchError => error
        raise SwitchError, "账号已切换。#{error.message}"
      end
    end
    0
  rescue SidebarSync::Error => error
    raise SwitchError, "尚未切号。#{error.message}"
  end

  def storage
    HOME_DIR
  end

  def lock
    FileUtils.mkdir_p(storage,mode:0700)
    File.open(File.join(storage,'switch.lock'),File::RDWR|File::CREAT,0600) do |f|
      raise SwitchError, '已有切换任务进行中' unless f.flock(File::LOCK_EX|File::LOCK_NB)
      yield
    end
  end

  def dispatch(args,input)
    if args==['list']
      puts JSON.generate(display)
      return 0
    end
    unless args.size==4 && args.first=='switch' && %w[--keep-sections --no-sections].include?(args.last) &&
           args[1].match?(UUID) && args[2].match?(UUID)
      raise SwitchError, '切换参数无效'
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    lock do
      perform(args[1],args[2],keep:args.last=='--keep-sections') do
        IO.select([input],nil,nil,8) && input.gets(8)=="SWITCH\n" &&
          Process.clock_gettime(Process::CLOCK_MONOTONIC)-started < 15
      end
    end
  end
end

if __FILE__==$0
  begin
    File.umask(0077)
    exit Switcher.new.dispatch(ARGV,STDIN)
  rescue SwitchError=>e
    warn e.message
    exit 2
  rescue StandardError
    warn '未能确认操作结果，请刷新并核对当前账号'
    exit 2
  end
end
