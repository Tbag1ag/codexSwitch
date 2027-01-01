# frozen_string_literal: true
require_relative 'layout_capture'

# Only move existing siblings. A drag is never repeated on an uncertain result.
module LayoutOrder
  ORDER_ERROR = SidebarCheck::Failure
  ORDER_SYSTEM = %w[pinned threads chats agents].freeze
  ORDER_BLOCKED = %w[menu menuitem dialog alertdialog sheet popover].freeze

  def order_items(section_key, items)
    unless section_key=='pinned' || section_key.to_s.start_with?('custom:')
      raise ORDER_ERROR,'不能拖动自动排序的栏目'
    end
    wanted=items.map{|item|order_id(item['type'],item['title'])}
    parts=order_view.last
    raise ORDER_ERROR,'排序分区不存在' unless parts.key?(section_key)
    restore=!parts[section_key][:open]
    begin
      parts=set_open(section_key,true) if restore
      result=order_apply(section_key,parts,wanted)
    ensure
      result=order_restore(parts,[section_key],false) if restore
    end
    result
  end

  def order_sections(order)
    parts=order_view.last
    extras=parts.keys-order
    unless (extras-ORDER_SYSTEM).empty? && (order-parts.keys).empty? && order.uniq==order
      raise ORDER_ERROR,'分区集合有变化，停止排序'
    end
    # Some accounts show additional empty system sections. Keep their slots.
    queue=order.dup
    wanted=parts.keys.map{|k| extras.include?(k) ? k : queue.shift}
    return parts if wanted==parts.keys
    opened=[]
    begin
      # Keep both headings on screen and avoid dropping onto a child row.
      parts.keys.each do |key|
        next unless parts[key][:open]
        opened << key
        parts=set_open(key,false)
      end
      result=order_apply(nil,parts,wanted)
    ensure
      result=order_restore(parts,opened,true) unless opened.empty?
    end
    raise ORDER_ERROR,'恢复开合后分区顺序有变化' unless result.keys==wanted
    result
  end

  private

  def order_id(type,title)
    unless %w[thread project].include?(type) && title.is_a?(String) && !norm(title).empty?
      raise ORDER_ERROR,'条目类型或标题不明'
    end
    [type,norm(title.unicode_normalize(:nfc))]
  end

  def order_view
    tree=snapshot
    if flatten(tree).any?{|node| ORDER_BLOCKED.include?(node['role'])}
      raise ORDER_ERROR,'窗口中还有菜单或弹窗，停止排序'
    end
    [tree,layout_parts(tree)]
  end

  def order_restore(parts,keys,goal)
    now=order_view.last
    unless now.keys.sort==parts.keys.sort && frame_states(now)==frame_states(parts)
      raise ORDER_ERROR,'分区状态已变化，无法安全恢复'
    end
    keys.reverse_each{|k|now=set_open(k,goal) unless now[k][:open]==goal}
    now
  end

  def order_frame(key,parts)
    tree,now=order_view
    unless frame_states(now)==frame_states(parts) && (!key || now.keys==parts.keys)
      raise ORDER_ERROR,'排序期间分区有变化'
    end
    nav=navigation(tree)
    entries=if key
      layout_rows(key,now.fetch(key)).map{|row|[order_id(row[:type],row[:title]),row[:button]]}
    else
      now.map{|k,part|[k,nav.find{|n|n['ref_id']==part[:ref]}]}
    end
    [tree,entries.map(&:first),entries.map(&:last),now]
  end

  def order_apply(key,parts,wanted)
    _,current,_=order_frame(key,parts)
    unless current.sort==wanted.sort && current.uniq==current
      raise ORDER_ERROR,'排序条目有缺失或重名'
    end
    until current==wanted
      first=current.each_index.find{|i|current[i]!=wanted[i]}
      last=current.each_index.to_a.reverse.find{|i|current[i]!=wanted[i]}
      # Handle a single downward move without repeatedly moving its neighbours.
      from,to=if current[first]==wanted[last]
        [first,last]
      else
        [current.index(wanted[first]),first]
      end
      expected=current.dup
      expected.insert(to,expected.delete_at(from))
      # A drag can be dropped by the OS. Only try again after ten identical
      # reads of the original order. Any partial change or rollback must stop.
      settled=0
      2.times do |attempt|
        order_drag(key,parts,current,from,to,attempt)
        10.times do
          sleep 0.18
          _,actual,_=order_frame(key,parts)
          if actual==expected
            settled+=1
            break if settled==2
          elsif actual!=current || settled>0
            raise ORDER_ERROR,'拖动后位置与预期不符，已停止'
          end
        end
        break if settled>0
      end
      raise ORDER_ERROR,'拖动后顺序未稳定，已停止' unless settled==2
      current=expected
    end
    _,final,_,now=order_frame(key,parts)
    raise ORDER_ERROR,'排序结果已回退' unless final==wanted
    now
  end

  def order_rect(node)
    box=node['bounds']
    rect=box.values_at('x','y','width','height') if box.is_a?(Hash)
    unless rect && rect.all?{|v|v.is_a?(Numeric) && v.finite?} && rect[2]>0 && rect[3]>0
      raise ORDER_ERROR,'无法确认拖动区域'
    end
    rect
  end

  def order_inside?(outer,inner)
    x,y,w,h=inner
    a,b,c,d=outer
    x>=a && y>=b && x+w<=a+c && y+h<=b+d
  end

  def order_window
    windows=desktop('list-windows')
    focused=windows.select{|w|w['is_focused']}
    w=focused.first
    unless focused.one? && !@window.to_s.empty? && w['id']==@window && w['visible'] &&
           !w['minimized'] && w['accessible']
      raise ORDER_ERROR,'ChatGPT 主窗口未聚焦'
    end
    [order_rect(w),windows.take_while{|other|other!=w}.select{|o|o['visible'] && !o['minimized']}]
  end

  def order_drag(key,parts,current,from,to,attempt)
    previous=nil
    scrolled=[]
    5.times do
      tree,ids,buttons=order_frame(key,parts)
      raise ORDER_ERROR,'拖动前顺序已变化' unless ids==current
      window,front=order_window
      nav=order_rect(navigation(tree).first)
      nodes=flatten(tree)
      pair=buttons.values_at(from,to)
      rects=pair.map do |b|
        unless actionable?(b) && b['role']=='button' && !Array(b['states']).include?('busy') &&
               nodes.one?{|n|n['ref_id']==b['ref_id']}
          raise ORDER_ERROR,'拖动按钮不可用或不唯一'
        end
        order_rect(b)
      end
      clipped=rects.each_index.find do |i|
        !order_inside?(window,rects[i]) || !order_inside?(nav,rects[i]) ||
          Array(pair[i]['states']).include?('offscreen')
      end
      if clipped
        raise ORDER_ERROR,'起点和终点无法同时显示' if scrolled.include?(clipped)
        scrolled << clipped
        desktop('scroll-to',pair[clipped]['ref_id'],'--headed')
        previous=nil
        sleep 0.2
        next
      end
      geometry=[window,nav,rects]
      unless previous==geometry
        previous=geometry
        sleep 0.12
        next
      end
      top,bottom=from<to ? rects : rects.reverse
      unless top[1]+top[3]<=bottom[1] && rects.all?{|r|r[2]>=12 && r[3]>=12}
        raise ORDER_ERROR,'拖动目标重叠或过小'
      end
      points=rects.each_with_index.map do |(x,y,w,h),i|
        fraction=i.zero? ? 0.5 : (from<to ? 0.75 : 0.25)
        point=[(x+w/2.0).round,(y+h*fraction).round,1,1]
        covered=front.any?{|o| order_inside?(order_rect(o),point)} || nodes.any? do |n|
          n!=pair[i] && %w[button combobox link textbox].include?(n['role']) && n['bounds'] &&
            order_inside?(order_rect(n),point)
        end
        raise ORDER_ERROR,'拖动按钮被遮挡' if covered
        desktop('wait','--element',pair[i]['ref_id'],'--predicate','actionable','--timeout','500')
        point.take(2)
      end
      raise ORDER_ERROR,'窗口位置已变化' unless order_window==[window,front]
      desktop('drag','--from',pair.first['ref_id'],"--to-xy=#{points.last.join(',')}",
              '--headed','--duration',attempt.zero? ? '380' : '680','--drop-delay','250','--timeout-ms','5000')
      return
    end
    raise ORDER_ERROR,'拖动位置未稳定'
  end
end
