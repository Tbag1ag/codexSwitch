# frozen_string_literal: true
require_relative 'layout_capture'

# Included by LayoutMirror. Only named, exact AX commands are permitted.
module LayoutEditor
  COMMANDS={
    'rename'=>['重命名','Rename'],
    'create'=>['新建分区','New section','Create section'],
    'delete_empty'=>['移除分区','Remove section']
  }.freeze
  SUBMIT={
    'rename'=>['保存','重命名','Save','Rename'],
    'create'=>['新建分区','创建分区','创建','Create','Create section']
  }.freeze
  DIALOG_ROLES=%w[dialog alertdialog sheet].freeze
  FIELD_ROLES=%w[textbox textfield textinput].freeze
  EDIT_ERROR=SidebarCheck::Failure
  class MenuBusy < SidebarCheck::Failure;end

  def edit_section(action)
    kind=action.fetch('kind')
    raise EDIT_ERROR,'未知分区操作' unless COMMANDS.key?(kind)
    old=kind=='rename' ? action['from'] : action['name']
    name=kind=='rename' ? action['to'] : action['name']
    [old,name].each do |s|
      unless s.is_a?(String) && !norm(s).empty? && !s.match?(/[[:cntrl:]]/) &&
             !LayoutCapture::SYSTEM_NAMES.values.flatten.include?(norm(s))
        raise EDIT_ERROR,'分区名无效'
      end
    end
    tree=snapshot
    editor_idle!(tree)
    before=layout_parts(tree)
    key=kind=='create' ? before.keys.find{|k|k.start_with?('custom:')} : "custom:#{old}"
    raise EDIT_ERROR,'缺少可用的自定义分区菜单' unless before.key?(key)
    if kind!='delete_empty' && before.values.any?{|p|norm(p[:name])==norm(name)}
      raise EDIT_ERROR,'目标分区已存在'
    end
    expected=before.keys.dup
    expected.delete(key) unless kind=='create'
    expected << "custom:#{name}" unless kind=='delete_empty'
    restore=kind=='delete_empty' && !before.fetch(key)[:open]
    begin
      if kind=='delete_empty'
        editor_empty!(restore ? set_open(key,true) : before,key)
        sleep 0.2
      end
      tree=snapshot
      editor_idle!(tree)
      current=editor_parts(tree,before,key,kind)
      press(editor_options(current.fetch(key))['ref_id'])
      item=editor_wait('无法确认分区菜单') do |screen|
        editor_parts(screen,before,key,kind)
        editor_command(screen,kind)
      end
      press(item.fetch('ref_id'))
      if kind=='delete_empty'
        editor_confirm_removal(before,key,old)
      else
        editor_name(kind,old,name)
      end
      editor_verify(expected)
    rescue StandardError
      if restore
        # Never click through a menu, dialog, or changed section collection.
        view=snapshot
        editor_idle!(view)
        now=layout_parts(view)
        set_open(key,false) if now.keys==before.keys && now.fetch(key)[:open]
      end
      raise
    end
  end

  private

  def editor_wait(message)
    10.times do
      view=snapshot
      value=yield(view)
      return value if value
      sleep 0.15
    end
    raise EDIT_ERROR,message
  end

  def editor_idle!(tree)
    if flatten(tree).any?{|n|(%w[menu menuitem]+DIALOG_ROLES).include?(n['role'])}
      raise MenuBusy,'窗口中还有菜单或弹窗'
    end
    if navigation(tree).any?{|n|FIELD_ROLES.include?(n['role'])}
      raise EDIT_ERROR,'侧栏已有其他输入框'
    end
  end

  def editor_parts(tree,before,key,kind)
    parts=layout_parts(tree)
    raise EDIT_ERROR,'编辑前分区已变化' unless parts.keys==before.keys
    editor_empty!(parts,key) if kind=='delete_empty'
    parts
  end

  def editor_empty!(parts,key)
    part=parts.fetch(key)
    list=part[:body].find{|n|n['role']=='list'}
    unless part[:open] && list && confirmed_empty?(list) && layout_rows(key,part).empty?
      raise EDIT_ERROR,'分区不为空，已停止移除'
    end
  end

  def editor_options(part)
    title=part.fetch(:name)
    labels=[norm("#{title} 的选项"),norm("Options for #{title}")]
    matches=part[:body].take_while{|n|n['role']!='list'}.select do |n|
      n['role']=='combobox' && labels.include?(norm(n['name']))
    end
    raise EDIT_ERROR,'无法确认分区菜单按钮' unless matches.one? && actionable?(matches.first)
    matches.first
  end

  def editor_command(tree,kind)
    nodes=flatten(tree)
    raise EDIT_ERROR,'分区菜单被其他窗口遮挡' if nodes.any?{|n|DIALOG_ROLES.include?(n['role'])}
    menus=nodes.select{|n|n['role']=='menu'}
    raise EDIT_ERROR,'分区菜单不唯一' if menus.size>1
    items=nodes.select{|n|n['role']=='menuitem'}
    return if items.empty?
    if menus.one?
      owned=flatten(menus.first)
      raise EDIT_ERROR,'无法确认菜单归属' unless items.all?{|i|owned.include?(i)}
    end
    found=COMMANDS.transform_values{|labels|items.select{|n|labels.include?(n['name'])}}
    raise EDIT_ERROR,'分区菜单命令不唯一' if found.values.any?{|list|list.size>1}
    return unless found.values.all?(&:one?)
    selected=found.fetch(kind).first
    raise EDIT_ERROR,'分区菜单命令不可用' unless actionable?(selected)
    selected
  end

  def editor_dialog(tree)
    dialogs=flatten(tree).select{|n|DIALOG_ROLES.include?(n['role'])}
    raise EDIT_ERROR,'弹窗不唯一' if dialogs.size>1
    dialogs.first
  end

  def editor_field(tree,kind,expected)
    dialog=editor_dialog(tree)
    region=dialog ? flatten(dialog) : navigation(tree)
    fields=region.select{|n|FIELD_ROLES.include?(n['role'])}
    return if fields.empty?
    raise EDIT_ERROR,'无法确认唯一分区输入框' unless fields.one?
    field=fields.first
    return unless actionable?(field) && Array(field['states']).include?('focused')
    return unless field['value'].to_s==expected
    if dialog
      labels=COMMANDS.fetch(kind)+SUBMIT.fetch(kind)+['重命名分区','Rename section']
      return unless region.any?{|n|labels.include?(n['name'])}
    end
    [field,dialog]
  end

  def editor_set_value(ref,value)
    # Keep the name out of shell commands, process arguments and the clipboard.
    raise EDIT_ERROR,'缺少辅助功能工具' unless SidebarCheck::AGENT
    raw,_,status=Open3.capture3(SidebarCheck::AGENT,'set-value',ref,'--stdin',
                              '--session',"sidebar-verify-#{Process.pid}",stdin_data:value)
    ok=status.success? && JSON.parse(raw.force_encoding('UTF-8'))['ok']
    raise EDIT_ERROR,'分区名称填写失败' unless ok
  rescue JSON::ParserError, SystemCallError
    raise EDIT_ERROR,'未能确认分区名称输入'
  end

  def editor_name(kind,old,name)
    initial=kind=='rename' ? old : ''
    field,dialog=editor_wait('未能确认分区名称输入框') {|view|editor_field(view,kind,initial)}
    editor_set_value(field.fetch('ref_id'),name)
    _,after=editor_wait('未能核实填写的分区名称') {|view|editor_field(view,kind,name)}
    raise EDIT_ERROR,'输入框位置变化' unless !!dialog==!!after
    if after
      buttons=flatten(after).select{|n|n['role']=='button' && SUBMIT.fetch(kind).include?(n['name'])}
      raise EDIT_ERROR,'未识别到分区保存按钮' unless buttons.one? && actionable?(buttons.first)
      press(buttons.first.fetch('ref_id'))
    else
      # A process-directed key is only allowed for the active main window,
      # after verifying the precise focused sidebar field and its full value.
      focused=desktop('list-windows','--app','ChatGPT').select{|w|w['is_focused']}
      unless focused.one? && focused.first['id'].to_s==@window.to_s && !@window.to_s.empty?
        raise EDIT_ERROR,'分区编辑窗口失去焦点'
      end
      desktop('press','return','--app','ChatGPT','--window-id',@window.to_s)
    end
  end

  def editor_confirm_removal(before,key,old)
    editor_wait('未确认空分区移除结果') do |tree|
      dialog=editor_dialog(tree)
      unless dialog
        next !layout_parts(tree).key?(key)
      end
      editor_parts(tree,before,key,'delete_empty')
      nodes=flatten(dialog)
      quoted=["「#{old}」","“#{old}”",%Q{"#{old}"}]
      named=nodes.any? do |n|
        next false unless %w[heading statictext dialog alertdialog].include?(n['role'])
        text=n['name'].to_s
        text==old || quoted.any?{|label|text.include?(label)}
      end
      buttons=nodes.select{|n|n['role']=='button' && COMMANDS['delete_empty'].include?(n['name'])}
      raise EDIT_ERROR,'未能确认移除对象' unless named && buttons.one? && actionable?(buttons.first)
      press(buttons.first.fetch('ref_id'))
      true
    end
  end

  def editor_verify(expected)
    observed=nil
    editor_wait('编辑后分区与预期不一致') do |tree|
      editor_idle!(tree)
      current=layout_parts(tree)
      stable=current.keys.sort==expected.sort && observed==current.keys
      observed=current.keys
      current if stable
    end
  end
end
