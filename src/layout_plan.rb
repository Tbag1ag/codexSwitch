# frozen_string_literal: true

# Pure, single-snapshot diff. No account data, GUI calls, or persistence.
# "source" is what was visible immediately before switching. All actions
# describe how the newly opened target must change to resemble that source.
class LayoutPlan
  class Error < StandardError; end
  class Invalid < Error; end
  class Ambiguous < Error; end

  SYSTEM = %w[pinned threads chats].freeze
  BUILTINS = (SYSTEM + ['agents']).freeze
  LOOSE = %w[threads chats].freeze
  TYPES = %w[project thread].freeze

  def initialize(source, target)
    @source = index(source)
    @target = index(target)
  end

  # Recompute after applying changes. An executor must never issue a removal
  # for delete_empty until a fresh read confirms that section is still empty.
  def actions
    rename = match_sections
    after = {}
    @target[:groups].each do |key, value|
      after[rename.fetch(key, key)] = value
    end
    order = @target[:order].map { |key| rename.fetch(key, key) }
    expected = @source[:groups]
    add = @source[:order] - order - BUILTINS
    surplus = order - @source[:order] - BUILTINS

    plan = rename.map do |old, desired|
      action('rename', 'from'=>name(old), 'to'=>name(desired))
    end
    add.each { |key| plan << action('create', 'name'=>name(key)) }

    # A move directly crosses sections. Avoid moving an item via Recents:
    # that intermediate state can disappear from a sorted or limited list.
    loose, moves, absent = [], [], []
    relevant = (@source[:managed] + @target[:managed]).uniq
    relevant.each do |item_key|
      desired = unique_row(@source, item_key)
      existing = unique_row(@target, item_key)
      item = (existing || desired).last
      dest = desired ? desired.first : natural_section(item)
      unless existing
        absent << action('missing', 'item'=>item, 'to'=>dest)
        next
      end
      from = rename.fetch(existing.first, existing.first)
      next if from == dest
      if LOOSE.include?(dest)
        loose << action('unassign', 'item'=>item, 'from'=>from)
      else
        moves << action('move', 'item'=>item, 'from'=>from, 'to'=>dest)
      end
    end
    # Surface unresolved rows before any write so callers can stop safely.
    plan = absent + plan + moves + loose
    surplus.each { |key| plan << action('delete_empty', 'name'=>name(key)) }

    unresolved = absent.map { |a| a['to'] }
    @source[:order].each do |key|
      next if key=='agents' || LOOSE.include?(key) || unresolved.include?(key)
      wanted = expected[key]['items']
      next if wanted.length < 2
      current = after.key?(key) ? after[key]['items'] : []
      # The app chooses the insertion point for moved rows. Explicitly set
      # order when inserting into a mixed project/thread or pinned list.
      before = current.map { |i| identity(i) }
      next if before == wanted.map { |i| identity(i) }
      plan << action('order_items', 'section'=>key, 'items'=>wanted.map(&:dup))
    end

    # The client can hide an empty built-in. Only order the shared ones:
    # an absent built-in is never a candidate for creation or deletion.
    desired_order = @source[:order] - (BUILTINS - order)
    if !add.empty? || order - surplus - (BUILTINS - @source[:order]) != desired_order
      plan << action('order_sections', 'order'=>desired_order)
    end
    @source[:order].each do |key|
      next if BUILTINS.include?(key) && !order.include?(key)
      open = expected[key]['open']
      next if after[key] && after[key]['open'] == open
      plan << action('disclosure', 'section'=>key, 'open'=>open)
    end
    plan
  end

  private

  def action(kind, params)
    {'kind'=>kind}.merge(params)
  end

  def name(key)
    raise Invalid, '不能把系统栏目作为自定义分区' unless key.start_with?('custom:')
    key.sub(/\Acustom:/, '')
  end

  def identity(item)
    [item['type'], norm(item['title'])]
  end

  def natural_section(item)
    item['type'] == 'project' ? 'threads' : 'chats'
  end

  def norm(value)
    raise Invalid, '布局中有空标题' unless value.is_a?(String) && value.valid_encoding?
    text = value.unicode_normalize(:nfc).gsub(/[[:space:]]+/, ' ').strip
    raise Invalid, '布局中有空标题' if text.empty?
    text
  end

  def plain(key)
    # Strip entire emoji graphemes, not ordinary digits or ASCII symbols.
    norm(name(key)).scan(/\X/).reject do |grapheme|
      grapheme.match?(/[\p{Extended_Pictographic}\p{Emoji_Presentation}\u20E3]/)
    end.join.gsub(/[[:space:]]+/, ' ').strip
  end

  def match_sections
    exact = (@source[:order] & @target[:order]) + BUILTINS
    source = (@source[:order] - exact).group_by { |k| plain(k) }
    target = (@target[:order] - exact).group_by { |k| plain(k) }
    result = {}
    source.each do |label, desired|
      next if label.empty? || !target.key?(label)
      old = target[label]
      raise Ambiguous, '分区名称去掉图标后存在重名' unless old.size == 1 && desired.size == 1
      result[old.first] = desired.first
    end
    result
  end

  def unique_row(layout, key)
    rows = layout[:lookup].fetch(key, [])
    raise Ambiguous, '同类型条目重名，不能确定归属' if rows.size > 1
    rows.first
  end

  def index(snapshot)
    unless snapshot.is_a?(Hash) && snapshot['sections'].is_a?(Array) && snapshot['order'].is_a?(Array)
      raise Invalid, '布局快照格式不完整'
    end
    groups = {}
    SYSTEM.each { |key| groups[key] = snapshot[key] }
    groups['agents'] = snapshot['agents'] if snapshot.key?('agents')
    names = {}
    snapshot['sections'].each do |s|
      raise Invalid, '分区格式不完整' unless s.is_a?(Hash)
      label = norm(s['name'])
      raise Ambiguous, '存在重名分区' if names[label]
      names[label] = true
      groups["custom:#{s['name']}"] = s
    end
    order = snapshot['order']
    raise Ambiguous, '分区顺序中有重复项' if order.uniq.size != order.size
    omitted = groups.keys-order
    hidden = omitted.all? do |key|
      BUILTINS.include?(key) && groups[key].is_a?(Hash) && groups[key]['open']==false && groups[key]['items']==[]
    end
    raise Invalid, '分区顺序与快照不一致' unless hidden && !(order & SYSTEM).empty? && (order-groups.keys).empty?

    lookup = Hash.new { |h, k| h[k] = [] }
    managed = []
    order.each do |key|
      group = groups[key]
      unless group.is_a?(Hash) && [true, false].include?(group['open']) && group['items'].is_a?(Array)
        raise Invalid, '栏目内容不完整'
      end
      next if key=='agents'
      group['items'].each do |item|
        raise Invalid, '无法识别条目类型' unless item.is_a?(Hash) && TYPES.include?(item['type'])
        if LOOSE.include?(key) && natural_section(item) != key
          raise Invalid, '系统栏目条目类型错误'
        end
        id = identity(item)
        lookup[id] << [key, item.dup]
        managed << id unless LOOSE.include?(key)
      end
    end
    {order:order, groups:groups, lookup:lookup, managed:managed}
  end
end
