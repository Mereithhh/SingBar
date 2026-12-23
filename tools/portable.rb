# frozen_string_literal: true
require_relative 'node_links'
require_relative 'clash_sets'

# A remote profile is data, not a ready-to-run program. Generate local inputs,
# controller, DNS and route actions. Unsupported policy never silently disappears.
class Portable
  attr_reader :pair_candidate, :sets
  PROTOCOLS = %w[vless shadowsocks trojan vmess tuic hysteria2].freeze
  PROBE = 'https://www.gstatic.com/generate_204'
  KEYS = %w[type tag server server_port password uuid method security alter_id flow tls transport network
            detour packet_encoding congestion_control].freeze
  MATCH = {'DOMAIN'=>'domain', 'DOMAIN-SUFFIX'=>'domain_suffix','DOMAIN-KEYWORD'=>'domain_keyword',
           'IP-CIDR'=>'ip_cidr','IP-CIDR6'=>'ip_cidr','DST-PORT'=>'port','SRC-PORT'=>'source_port','NETWORK'=>'network'}.freeze
  def initialize(body,nodes_only)
    @body = body.sub(/\A\uFEFF/,'').strip
    @only = nodes_only
    @groups = []
    @rules = []
    @nodes = []
    @direct = 'DIRECT'
  end

  def parse
    if @body.start_with?('{')
      source = JSON.parse(@body)
      source.key?('outbounds') ? native(source) : clash(source)
    elsif @body.match?(/^(?:proxies|proxy-groups|proxy-providers|rules)\s*:/)
      clash(YAML.safe_load(@body,permitted_classes:[],aliases:false))
    else
      @nodes = NodeLinks.parse(@body)
      @format = '节点链接'
    end
    assemble
  rescue JSON::ParserError, Psych::Exception
    raise SyncError, '订阅不是有效的 JSON 或 YAML，暂不支持 YAML 引用'
  rescue ArgumentError, KeyError, NoMethodError, TypeError
    raise SyncError, '节点字段缺失或格式不正确'
  end

  def policy_error
    raise SyncError, '存在不兼容的策略、规则或 DNS。可手动选择「仅节点」使用本地规则'
  end

  def clash(source)
    @format = 'Clash'
    proxies = source.fetch('proxies',[])
    raise SyncError, '需要内含节点的配置，不能只有远程提供器' if proxies.empty?
    @nodes = proxies.each_with_index.map do |p,i|
      begin
        NodeLinks.clash(p)
      rescue SyncError => e
        raise SyncError, "节点 #{i+1}：#{e.message}"
      end
    end
    return if @only
    # Reuse the first response when a provider can supply matching native
    # rules. Never infer a second URL from fields inside the document.
    if proxies.all? { |p| %w[ss vless].include?(p['type']) } &&
       source['proxy-groups'].is_a?(Array) && source['proxy-groups'].any? { |g| g['type']=='fallback' } &&
       source['rules'].is_a?(Array) && source['rules'].any? { |r| r.to_s.match?(/\A(?:GEOSITE|GEOIP|AND),/) } &&
       source['rules'].none? { |r| r.to_s.match?(/\A\s*RULE-SET\s*,/) } &&
       !source['proxy-providers'] && !source['script'] && !source['sub-rules']
      @pair_candidate = source
    end
    policy_error if %w[proxy-providers script sub-rules].any? { |k| source[k] && !source[k].empty? }
    @sets = ClashSets.new(source['rule-providers'] || {})
    policy_error unless source.fetch('mode','rule').to_s.downcase == 'rule'
    policy_error if source.dig('dns','enable') || !source.fetch('hosts',{}).empty?
    source.fetch('proxy-groups',[]).each do |g|
      policy_error if g['use'] || g['include-all'] || g['filter'] || g['exclude-filter']
      group(g.fetch('name'),g.fetch('type'),g.fetch('proxies'),nil,g.fetch('interval',300),g)
    end
    rules = source.fetch('rules',[])
    rules.each_with_index do |line,i|
      kind,value,target,opt,*tail = line.split(',',-1).map(&:strip)
      if kind == 'MATCH'
        policy_error unless i == rules.length-1 && !target && value != 'REJECT'
        @final = value
        next
      end
      policy_error if !target || !tail.empty? || (opt && opt != 'no-resolve')
      key = kind == 'RULE-SET' ? 'rule_set' : MATCH[kind] || policy_error
      @sets.reference(value,opt) if key == 'rule_set'
      policy_error if opt && !%w[ip_cidr rule_set].include?(key)
      value = Integer(value) if %w[port source_port].include?(key)
      value = value.downcase if key == 'network'
      rule = target == 'REJECT' ? {'action'=>'reject'} : {'outbound'=>target}
      @rules << rule.merge(key=>value)
    end
    policy_error if !rules.empty? && !@final
  end

  def native(src)
    @format = 'sing-box'
    out = src.fetch('outbounds')
    direct = out.select { |o| o['type']=='direct' }
    policy_error if direct.size > 1 && !@only
    @direct = direct.first.fetch('tag','DIRECT') unless direct.empty?
    out.each_with_index do |o,i|
      case o.fetch('type')
      when 'direct'
        policy_error unless @only || (o.keys-%w[type tag]).empty?
      when 'selector','urltest'
        next if @only
        policy_error unless (o.keys-%w[type tag outbounds default url interval tolerance interrupt_exist_connections]).empty?
        policy_error if o['interrupt_exist_connections']
        seconds = o['interval'] ? duration(o['interval']) : 300
        group(o.fetch('tag'),o['type']=='selector' ? 'select' : 'url-test',o.fetch('outbounds'),o['default'],seconds,o)
      when 'block','dns'
        policy_error unless @only
      else
        @nodes << (o['tag'].to_s.empty? ? o.merge('tag'=>"#{o.fetch('type').upcase} #{i+1}") : o)
      end
    end
    return if @only
    policy_error if src['dns'] || src['endpoints'] || src['services'] || src['providers']
    route = src.fetch('route',{})
    policy_error unless (route.keys-%w[final rules rule_set auto_detect_interface]).empty? && route.fetch('rule_set',[]).empty?
    @final = route['final']
    @final ||= out.first['tag'] if !route.fetch('rules',[]).empty? || !@groups.empty?
    route.fetch('rules',[]).each do |r|
      policy_error unless (r.keys-(MATCH.values+%w[ip_is_private protocol action outbound])).empty?
      policy_error unless ['reject','route'].include?(r.fetch('action','route'))
      policy_error if r['action'] != 'reject' && !r['outbound']
      @rules << r
    end
  end

  def duration(value)
    policy_error unless value.is_a?(String) && value.match?(/\A(?:\d+h)?(?:\d+m)?(?:\d+s)?\z/)
    value.scan(/(\d+)([hms])/).sum { |n,unit| n.to_i * {'h'=>3600,'m'=>60,'s'=>1}.fetch(unit) }
  end

  def group(tag,kind,members,default=nil,interval=300,options={})
    policy_error unless %w[select fallback url-test].include?(kind) && members.is_a?(Array) && members.size.between?(1,500)
    policy_error unless members.uniq == members && (!default || members.include?(default))
    seconds = Integer(interval).clamp(60,86400)
    g = {'tag'=>tag,'type'=>kind,'members'=>members,'default'=>default,'interval'=>seconds}
    if options.key?('tolerance')
      value = options['tolerance']
      policy_error unless kind == 'url-test' && value.is_a?(Integer) && value.between?(0,65535)
      g['tolerance'] = value
    end
    @probe_replaced = true if options['url'] && options['url'] != PROBE
    @groups << g
  end

  def validate_node(o)
    raise SyncError, '不支持此节点协议' unless PROTOCOLS.include?(o['type'])
    raise SyncError, '节点含不支持的额外参数' unless (o.keys - KEYS).empty?
    raise SyncError, '节点地址或端口无效' unless o['server'].is_a?(String) && !o['server'].empty? &&
      o['server_port'].is_a?(Integer) && o['server_port'].between?(1,65535)
    %w[uuid password].each do |k|
      required = k == 'uuid' ? %w[vless vmess tuic] : %w[shadowsocks trojan tuic hysteria2]
      next unless required.include?(o['type'])
      raise SyncError, '节点凭据不完整' unless o[k].is_a?(String) && !o[k].empty?
    end
    tls = o.fetch('tls',{})
    unless (tls.keys - %w[enabled server_name alpn utls reality]).empty? &&
           (tls.fetch('utls',{}).keys-%w[enabled fingerprint]).empty? &&
           (tls.fetch('reality',{}).keys-%w[enabled public_key short_id]).empty?
      raise SyncError, '不支持此 TLS 参数或跳过证书验证'
    end
    if (t = o['transport'])
      raise SyncError, '传输参数不兼容' unless %w[ws grpc].include?(t['type']) &&
        (t.keys - %w[type path headers service_name]).empty? && (t.fetch('headers',{}).keys - ['Host']).empty?
    end
  end

  def assemble
    raise SyncError, '需要 1–500 个节点' unless @nodes.size.between?(1,500)
    @nodes.each { |o| validate_node(o) }
    names = @nodes.map { |o| o.fetch('tag') }
    tags = names + @groups.map { |g| g['tag'] } + [@direct]
    raise SyncError, '节点或组名重复、过长或含不支持的字符' unless tags.size <= 511 && tags.uniq == tags &&
      tags.all? { |n| n.is_a?(String) && n.bytesize.between?(1,250) && !n.match?(/[[:cntrl:]\/]/) && !%w[. ..].include?(n) }
    generated_group = @groups.none? { |g| g['type']=='select' }
    if generated_group
      name = '节点选择'
      name += ' +' while tags.include?(name)
      group(name,'select',@groups.map { |g| g['tag'] }+names)
      tags << name
    end
    primary = @groups.find { |g| g['type']=='select' }['tag']
    final = @final || primary
    refs = [final]+@groups.flat_map { |g| g['members'] }+@rules.map { |r| r['outbound'] }.compact+@nodes.map { |o| o['detour'] }.compact
    policy_error unless (refs-tags).empty?
    # Reject cycles before sending arbitrary graphs to the core.
    deps = @groups.map { |g| [g['tag'],g['members']] }.to_h
    @nodes.each { |o| deps[o['tag']] = [o['detour']] if o['detour'] }
    until deps.empty?
      leaves = deps.keys.select { |key| deps[key].none? { |member| deps.key?(member) } }
      policy_error if leaves.empty?
      leaves.each { |key| deps.delete(key) }
    end
    outs = @groups.map do |g|
      o = {'type'=>g['type']=='url-test' ? 'urltest' : 'selector','tag'=>g['tag'],'outbounds'=>g['members']}
      default = g.delete('default')
      o['default'] = default if default
      if g['type'] == 'url-test'
        o.merge!('url'=>PROBE,'interval'=>"#{g['interval']}s")
        o['tolerance'] = g.delete('tolerance') if g.key?('tolerance')
      end
      g['url'] = PROBE
      o
    end
    rules = [{'action'=>'sniff'}, {'protocol'=>'dns','action'=>'hijack-dns'},
             {'clash_mode'=>'direct','outbound'=>@direct},{'clash_mode'=>'global','outbound'=>primary}]
    generated_route = @rules.empty? && !@final
    rules << {'ip_is_private'=>true,'outbound'=>@direct} if generated_route
    route = {'auto_detect_interface'=>true,'default_domain_resolver'=>'system','rules'=>rules+@rules,'rule_set'=>[],'final'=>final}
    dns = {'servers'=>[{'tag'=>'system','type'=>'local'}],'final'=>'system'}
    config = {'log'=>{'level'=>'error'},'outbounds'=>outs+@nodes+[{'type'=>'direct','tag'=>@direct}],
              'dns'=>dns,'route'=>route}
    meta = {'groups'=>@groups,'primary'=>primary,'nodeCount'=>names.size,'ruleCount'=>@rules.size+1,
            'updated'=>Time.now.to_i,'format'=>@format,'nodesOnly'=>@only}
    meta['probeReplaced'] = true if @probe_replaced
    meta['generatedGroup'] = true if generated_group
    meta['generatedRoute'] = true if generated_route
    [config,meta]
  end
end
