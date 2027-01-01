# frozen_string_literal: true
require_relative 'layout_capture'

module LayoutMove
  MOVE_ERROR=SidebarCheck::Failure
  MOVE_MENU=['移至分区','Move to section'].freeze
  MOVE_PIN={
    'thread'=>[['置顶','置顶聊天','Pin','Pin chat'],['取消置顶','取消置顶聊天','Unpin','Unpin chat']],
    'project'=>[['置顶项目','Pin project'],['取消置顶项目','Unpin project']]
  }.freeze
  MOVE_NEW=['新建分区…','新建分区...','New section…','New section...'].freeze

  # The caller supplies a fresh unique row and verifies the resulting layout.
  # Send at most one command that can modify the row.
  def move_row(row,action)
    move_validate(row,action)
    begin
      desktop('right-click',row[:ref])
      sleep 0.45
      tree=snapshot
      control,sub,pin=move_context(tree,action)
      if action['to']=='pinned' || (action['kind']=='unassign' && action['from']=='pinned')
        return move_click(tree,pin)
      end
      raise MOVE_ERROR,'没有可确认的移至分区菜单' unless control && sub
      target=move_target(sub,action)
      if move_hidden?(sub) || move_hidden?(target)
        move_click(tree,control)
        # The parent menu can already be selected while the last row is
        # still being laid out. Refresh only the view, never the action.
        opened=nil
        5.times do |attempt|
          sleep(attempt.zero? ? 0.45 : 0.2)
          tree=snapshot
          control,opened,_=move_context(tree,action)
          unless opened && move_names(opened)==move_names(sub)
            raise MOVE_ERROR,'分区子菜单内容已变化'
          end
          target=move_target(opened,action)
          next if move_hidden?(opened) || move_hidden?(target)
          break if Array(control['states']).include?('selected')
        end
        raise MOVE_ERROR,'分区子菜单未打开' if move_hidden?(opened)
      end
      raise MOVE_ERROR,'尚未选中移至分区菜单' unless Array(control['states']).include?('selected')
      move_click(tree,target)
    rescue StandardError
      move_dismiss
      raise
    end
  end

  private

  def move_validate(row,action)
    item=action['item']
    from=action['from']
    to=action['to']
    valid_section=lambda do |key|
      key.is_a?(String) && key.start_with?('custom:') && !norm(key.sub(/\Acustom:/,'')).empty?
    end
    loose=row[:type]=='thread' ? 'chats' : 'threads'
    route=if action['kind']=='unassign'
      to.nil? && (from=='pinned' || valid_section.call(from))
    elsif action['kind']=='move'
      from!=to && (from==loose || from=='pinned' || valid_section.call(from)) &&
        (to=='pinned' || valid_section.call(to))
    end
    button=row[:button]
    unless route && MOVE_PIN.key?(row[:type]) && item.is_a?(Hash) && row[:type]==item['type'] &&
           row[:title]==item['title'] && !norm(row[:title]).empty? && !@window.to_s.empty? &&
           actionable?(button) && button['role']=='button' && button['name']==row[:title] &&
           button['ref_id']==row[:ref] && !Array(button['states']).include?('busy')
      raise MOVE_ERROR,'条目或移动路径不匹配'
    end
  end

  def move_hidden?(node)
    !(Array(node['states']) & %w[offscreen hidden invisible busy disabled]).empty?
  end

  def move_names(sub)
    sub.fetch('children',[]).map{|n|n['name']}
  end

  def move_command!(tree,node)
    unless actionable?(node) && node['role']=='menuitem' && !move_hidden?(node) &&
           Array(node['available_actions']).include?('Click') &&
           flatten(tree).one?{|n|n['ref_id']==node['ref_id']}
      raise MOVE_ERROR,'菜单命令不可用或不唯一'
    end
  end

  def move_click(tree,node)
    move_command!(tree,node)
    desktop('click',node['ref_id'])
  end

  # The host may wrap commands in groups. Stop at the first menu item on
  # each path, so commands inside a submenu never masquerade as main ones.
  def move_main(node,owner=nil,groups={})
    if node['role']=='menuitem'
      (groups[owner] ||= []) << node
    else
      owner=node.object_id if node['role']=='menu'
      Array(node['children']).each{|child|move_main(child,owner,groups)}
    end
    groups
  end

  # A section may be named "归档" or "删除". Never search for its name in the
  # flattened tree: only direct children of the exact submenu are eligible.
  def move_context(tree,action)
    nodes=flatten(tree)
    if nodes.any?{|n|%w[sheet dialog alertdialog].include?(n['role'])}
      raise MOVE_ERROR,'菜单被弹窗遮挡'
    end
    roots=move_main(tree).values.select{|items|items.any?{|n|!move_hidden?(n)}}
    raise MOVE_ERROR,'无法识别唯一条目菜单' unless roots.one?
    main=roots.first
    pins=main.select{|n|MOVE_PIN.values.flatten.include?(n['name'])}
    expected=MOVE_PIN.fetch(action['item']['type'])[action['from']=='pinned' ? 1 : 0]
    raise MOVE_ERROR,'置顶状态或类型已变化' unless pins.one? && expected.include?(pins.first['name'])
    pin=pins.first
    move_command!(tree,pin)
    raise MOVE_ERROR,'置顶命令不明确' unless Array(pin['children']).empty?
    controls=main.select{|n|MOVE_MENU.include?(n['name'])}
    from=action['from']
    if controls.empty? && !from.start_with?('custom:') && !action['to'].to_s.start_with?('custom:')
      return [nil,nil,pin]
    end
    raise MOVE_ERROR,'移至分区命令不唯一' unless controls.one?
    control=controls.first
    move_command!(tree,control)
    children=Array(control['children'])
    sub=children.first
    unless children.one? && sub['role']=='menu' && sub['name']==control['name'] &&
           Array(sub['children']).all?{|n|n['role']=='menuitem' || n['role']=='separator'}
      raise MOVE_ERROR,'未确认移至分区子菜单'
    end
    names=move_names(sub).compact
    checked=names.grep(/\A✓/)
    removals=names.grep(/\A(?:从“.*”中移除|Remove from .*)\z/)
    if from.start_with?('custom:')
      title=from.sub(/\Acustom:/,'')
      unless checked.one? && norm(checked.first.sub(/\A✓/,''))==norm(title) &&
             removals.one? && move_remove_names(title).include?(removals.first)
        raise MOVE_ERROR,'条目当前所属分区已变化'
      end
    elsif checked.any? || removals.any?
      raise MOVE_ERROR,'条目已经归入其他分区'
    end
    [control,sub,pin]
  end

  def move_remove_names(name)
    ["从“#{name}”中移除","Remove from “#{name}”","Remove from #{name}"]
  end

  def move_target(sub,action)
    if action['kind']=='unassign'
      names=move_remove_names(action['from'].sub(/\Acustom:/,''))
    else
      name=action['to'].sub(/\Acustom:/,'')
      if MOVE_NEW.include?(name) || name.match?(/\A(?:✓|从“.*”中移除|Remove from )/)
        raise MOVE_ERROR,'分区名与菜单命令冲突'
      end
      names=[name]
    end
    matches=sub.fetch('children',[]).select{|n|n['role']=='menuitem' && names.include?(n['name'])}
    unless matches.one? && Array(matches.first['children']).empty?
      raise MOVE_ERROR,'没有唯一匹配的目标分区'
    end
    matches.first
  end

  def move_dismiss
    2.times do
      nodes=flatten(snapshot)
      break if nodes.any?{|n|%w[sheet dialog alertdialog].include?(n['role'])}
      break unless nodes.any?{|n|n['role']=='menuitem' && !move_hidden?(n) &&
        (MOVE_MENU+MOVE_PIN.values.flatten).include?(n['name'])}
      desktop('press','--app','ChatGPT','--window-id',@window,'--headed','escape')
      sleep 0.25
    end
  end
end
