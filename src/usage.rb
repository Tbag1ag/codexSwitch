# frozen_string_literal: true
require_relative 'backend'
require 'json'
require 'open3'
require 'time'

class SystemUsage
  class Unavailable < StandardError; end
  PLANS = {
    'prolite' => 'Pro Lite', 'pro' => 'Pro', 'plus' => 'Plus', 'free' => 'Free',
    'team' => 'Team', 'business' => 'Business', 'enterprise' => 'Enterprise',
    'edu' => 'Edu', 'go' => 'Go', 'promax' => 'Pro Max'
  }.freeze
  UUID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i

  # Use only CodexBar's OAuth response. Never print or persist raw CLI output.
  def query(*args)
    Open3.popen3(Backend.cli,*args) do |input,out,err,wait|
      input.close
      reader = Thread.new { out.read }
      drain = Thread.new { err.read }
      unless wait.join(args.first=='usage' ? 15 : 4)
        Process.kill('TERM',wait.pid) rescue nil
        wait.join(1) || (Process.kill('KILL',wait.pid) rescue nil)
        raise Unavailable, '请求超时，请刷新'
      end
      raise Unavailable, 'CodexBar 暂时无法读取用量' unless wait.value.success?
      drain.join
      JSON.parse(reader.value)
    end
  end

  def account
    list=query('codex-accounts','list','--json')
    raise Unavailable, '账号列表不可用' unless list.is_a?(Array) && list.all?{|a|a.is_a?(Hash)}
    active=list.select{|a|a['isSystemAccount']==true}
    raise Unavailable, '无法确认当前账号' unless active.size==1
    id=active.first['id'].to_s
    email=active.first['email'].to_s.strip.downcase
    unless id.match?(UUID) && email.match?(/\A[^@\s]+@[^@\s]+\z/) &&
           list.count{|a|a['id'].to_s.casecmp?(id)}==1 &&
           list.count{|a|a['email'].to_s.strip.downcase==email}==1
      raise Unavailable, '无法唯一识别当前账号'
    end
    [id,email]
  end

  def to_epoch(value)
    Time.iso8601(value.to_s).to_i
  rescue ArgumentError
    nil
  end

  def window(data)
    return unless data.is_a?(Hash)
    used=data['usedPercent']
    minutes=data['windowMinutes']
    return unless used.is_a?(Numeric) && used.finite? && (0..100).cover?(used)
    return unless minutes.is_a?(Integer) && minutes>0
    {used:used, minutes:minutes, reset:to_epoch(data['resetsAt'])}
  end

  def read
    id,email=account
    raw=query('usage','--provider','codex','--source','oauth','--json','--no-credits')
    raise Unavailable, '账号已切换，请重新刷新' unless [id,email]==account
    raise Unavailable, '用量数据不可用' unless raw.is_a?(Array)
    found=raw.select do |row|
      next false unless row.is_a?(Hash) && row['provider']=='codex' && row['source']=='oauth' && !row['error']
      usage=row['usage']
      next false unless usage.is_a?(Hash)
      emails=[usage['accountEmail'],usage.dig('identity','accountEmail')].compact.map{|e|e.to_s.strip.downcase}.uniq
      emails==[email]
    end
    raise Unavailable, '当前账号用量未确认' unless found.size==1
    usage=found.first.fetch('usage')
    updated=to_epoch(usage['updatedAt'])
    now=Time.now.to_i
    raise Unavailable, '用量未更新，请刷新' unless updated && updated.between?(now-900,now+90)
    windows=%w[primary secondary].map{|key|window(usage[key])}.compact.sort_by{|entry|entry[:minutes]}
    raise Unavailable,'暂无有效用量周期' if windows.empty? || windows.uniq{|w|w[:minutes]}.size!=windows.size
    plan=usage.dig('planObservation','rawPlan') || usage['loginMethod']
    key=plan.to_s.downcase.gsub(/[ _-]/,'').sub(/\Achatgpt/,'')
    {id:id, plan:PLANS.fetch(key,'Codex'), updatedAt:updated, windows:windows}
  end
end

if __FILE__==$0
  begin
    puts JSON.generate(SystemUsage.new.read)
  rescue SystemUsage::Unavailable=>e
    puts e.message
    exit 1
  rescue StandardError
    puts '用量暂时不可用'
    exit 1
  end
end
