# frozen_string_literal: true
require_relative 'layout_editor'
require_relative 'layout_order'
require_relative 'layout_move'
require_relative 'layout_plan'

class LayoutMirror < LayoutCapture
  include LayoutEditor
  include LayoutOrder
  include LayoutMove
  class Missing < Failure; end
  attr_reader :stage

  def prepare
    attempts=0
    begin
      super
    rescue Permission
      raise
    rescue Failure
      attempts+=1
      raise Failure,'请解锁 Mac 并保持 ChatGPT 主窗口可见' if attempts>=4
      sleep 0.5
      retry
    end
  end

  def press(ref)
    desktop('click',ref)
  end

  def snapshot
    desktop('snapshot','--app','ChatGPT','--window-id',@window,'--compact',
            '--include-bounds','--max-depth','34','--timeout-ms','6000').fetch('tree')
  end

  def idle_parts
    attempts=0
    begin
      view=snapshot
      editor_idle!(view)
      layout_parts(view)
    rescue LayoutEditor::MenuBusy
      attempts+=1
      raise if attempts>=5
      sleep 0.25
      retry
    end
  end

  def set_open(key,goal)
    before=idle_parts
    return before if before.fetch(key)[:open]==goal
    press(before[key][:ref])
    expected=frame_states(before).merge(key=>goal)
    last=nil
    10.times do
      sleep 0.15
      parts=checked_frame(before)
      next unless frame_states(parts)==expected
      begin
        value=goal ? layout_items(key,parts.fetch(key)) : []
        return parts if last==value
        last=value
      rescue Pending
        last=nil
      end
    end
    raise Failure,'分区开合未稳定'
  end

  def row_for(parts,key,item)
    rows=layout_rows(key,parts.fetch(key))
    hits=rows.select{|r|r[:type]==item['type'] && norm(r[:title])==norm(item['title'])}
    raise Failure,'条目不存在或有重名' unless hits.one? && hits.first[:title]==item['title']
    hits.first
  end

  # Work on a single open list. Other lists are restored from the source
  # after all moves; closing them first also keeps native menus on-screen.
  def isolate(key)
    parts=idle_parts
    parts.keys.each{|k|parts=set_open(k,false) if k!=key && parts[k][:open]}
    key ? set_open(key,true) : parts
  end

  def transfer(action)
    key=action.fetch('from')
    item=action.fetch('item')
    parts=isolate(key)
    with_full_page(key,parts) do |fresh|
      row=row_for(fresh,key,item)
      if Array(row[:button]['states']).include?('offscreen')
        desktop('scroll-to',row[:ref],'--headed')
        sleep 0.25
        row=row_for(idle_parts,key,item)
      end
      raise Failure,'目标行不可见' if Array(row[:button]['states']).include?('offscreen')
      move_row(row,action)
      10.times do
        sleep 0.22
        current=idle_parts
        break unless current[key] && current[key][:open]
        return unless layout_items(key,current[key]).include?(item)
      end
      raise Failure,'移动后条目仍在原位' if idle_parts.key?(key)
    end
  end

  def restore_states(states)
    parts=idle_parts
    states.each do |key,open|
      parts=set_open(key,open) if parts[key] && parts[key][:open]!=open
    end
  end

  def states(layout)
    layout['order'].to_h do |k|
      group=k.start_with?('custom:') ? layout['sections'].find{|s|"custom:#{s['name']}"==k} : layout[k]
      [k,group.fetch('open')]
    end
  end

  def apply(action)
    @stage=action.fetch('kind')
    case @stage
    when 'create','rename','delete_empty'
      isolate(nil)
      edit_section(action)
    when 'move','unassign'
      transfer(action)
    when 'order_items'
      key=action.fetch('section')
      with_full_page(key,isolate(key)){order_items(key,action.fetch('items'))}
    when 'order_sections'
      isolate(nil)
      order_sections(action.fetch('order'))
    else
      raise Failure,'布局操作无效'
    end
  end

  def mirror(source,target,&guard)
    @stage='plan'
    plan=LayoutPlan.new(source,target).actions
    raise Missing,'目标账号缺少条目' if plan.any?{|a|a['kind']=='missing'}
    prepare
    original=states(target)
    wanted=states(source)
    begin
      plan.each do |action|
        next if action['kind']=='disclosure'
        guard.call
        apply(action)
        if action['kind']=='rename'
          original["custom:#{action['to']}"]=original.delete("custom:#{action['from']}")
        end
      end
      guard.call
      @stage='disclosure'
      restore_states(original.merge(wanted)) unless plan.empty?
      @stage='verify'
      sleep 0.8
      final=capture_layout
      guard.call
      raise Failure,'复读结果与切换前不一致' unless LayoutPlan.new(source,final).actions.empty?
      true
    rescue Failure, KeyError, LayoutPlan::Error
      if !plan.empty? && @stage!='verify'
        guard.call
        restore_states(original)
      end
      raise
    end
  end
end
