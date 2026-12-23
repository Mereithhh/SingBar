# frozen_string_literal: true
# No service credentials in argv or logs. Only used for setup and snapshot refresh.
require 'yaml'
require 'json'
require 'uri'
require 'net/http'
require 'fileutils'
require 'securerandom'
require 'digest'
require 'timeout'
require 'time'
require 'date'
require_relative 'rule_files'
require_relative 'portable'
require 'ipaddr'
require 'socket'

class SyncError < StandardError; end

class Subscription
  ROOT = File.join(Dir.home, 'Library/Application Support/SingBar')
  def initialize(root, core)
    @root, @core = root, core
    FileUtils.mkdir_p(root, mode: 0700)
    raise SyncError, '数据目录权限不正确' unless File.owned?(root) && !File.symlink?(root)
    File.chmod(0700, root)
  end

  def atomic(name, value)
    dest = File.join(@root, name)
    tmp = dest + '.' + SecureRandom.hex(6)
    File.open(tmp, 'wx', 0600) { |file| file.write(JSON.generate(value)) }
    File.rename(tmp, dest)
  ensure
    FileUtils.rm_f(tmp) if tmp
  end

  def yaml(raw)
    YAML.safe_load(raw, permitted_classes: [Date, Time], aliases: false)
  end

  def active_snapshot
    index = File.join(@root, 'index.json')
    return unless File.file?(index)
    id = JSON.parse(File.read(index)).fetch('current')
    raise SyncError, '配置编号不正确' unless id.is_a?(String) && id.match?(/\A[0-9a-f]{24}\z/)
    File.join(@root,id)
  end

  def source
    # Read only SingBar's verified source. Rollback follows the same index.
    previous = active_snapshot
    if previous
      path = File.join(previous, 'source.json')
      return JSON.parse(File.read(path)) if File.file?(path)
    end
    raise SyncError, '此配置没有远程来源' if index_file_exists_and_not_legacy?
    legacy = File.join(@root, 'source.json')
    return JSON.parse(File.read(legacy)) if File.file?(legacy)
    raise SyncError, '请在设置中添加订阅地址'
  end

  def index_file_exists_and_not_legacy?
    path = File.join(@root,'index.json')
    File.file?(path) && JSON.parse(File.read(path))['key']
  end

  def from_link(link, mode='auto')
    raise SyncError, '订阅地址格式错误' unless link.bytesize.between?(1,4096) && !link.match?(/[[:space:][:cntrl:]]/)
    raise SyncError, '只支持 HTTPS 订阅地址，不接受账号密码或片段' unless valid_subscription?(URI(link))
    {'url'=>link, 'choices'=>{}, 'mode'=>mode}
  rescue URI::InvalidURIError
    raise SyncError, '请检查 HTTPS 订阅地址格式'
  end

  def valid_subscription?(uri)
    uri.is_a?(URI::HTTPS) && !uri.host.to_s.empty? && uri.port.between?(1,65535) && !uri.userinfo && !uri.fragment
  end

  NON_PUBLIC = %w[0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
                  192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24
                  224.0.0.0/3 2001:db8::/32 2002::/16].map { |block| IPAddr.new(block) }.freeze
  def public_address?(text)
    ip = IPAddr.new(text)
    (!ip.ipv6? || IPAddr.new('2000::/3').include?(ip)) && NON_PUBLIC.none? { |net| net.include?(ip) }
  end

  def download(uri, rules: false, etag: nil, provider: false)
    raise SyncError, '需要有效的 HTTPS 地址' unless valid_subscription?(uri)
    addresses = Addrinfo.getaddrinfo(uri.hostname,uri.port,nil,:STREAM).map(&:ip_address)
    raise SyncError, '远程订阅和规则库只允许公网地址' unless !addresses.empty? && addresses.all? { |ip| public_address?(ip) }
    # Net::HTTP on macOS Ruby 2.6 connects using #address, while SNI and
    # verification use the original hostname in @address. Set Host explicitly.
    address = addresses.find { |a| !a.include?(':') } || addresses.first
    client = Net::HTTP.new(uri.hostname,uri.port,nil)
    if client.respond_to?(:ipaddr=)
      client.ipaddr = address
    else
      client.define_singleton_method(:address) { address }
    end
    client.use_ssl = true
    client.verify_mode = OpenSSL::SSL::VERIFY_PEER
    client.open_timeout = 6
    client.read_timeout = 12
    client.max_retries = 1
    body = ''.b
    limit = rules ? RuleFiles::LIMIT : 2_097_152
    headers = {'User-Agent'=>'Mozilla/5.0 SingBar/1.7', 'Host'=>uri.port==443 ? uri.host : "#{uri.host}:#{uri.port}"}
    headers['If-None-Match'] = etag if (rules || provider) && etag
    response = client.get(uri.request_uri, headers) do |chunk|
      body << chunk
      raise SyncError, '更新文件超出大小限制' if body.bytesize > limit
    end
    return [nil,etag] if (rules || provider) && etag && response.code == '304'
    raise SyncError, "下载失败（HTTP #{response.code}）" unless response.code == '200'
    return [body,response['etag']] if rules
    return [body.force_encoding('UTF-8'),response['etag']] if provider
    metadata(response)
    body.force_encoding('UTF-8')
  end

  def metadata(response)
    @quota ||= {}
    response['subscription-userinfo'].to_s.scan(/(?:^|;)\s*(upload|download|total|expire)\s*=\s*(\d{1,18})(?=\s*(?:;|$))/i) do |k,v|
      @quota[k.downcase] = v.to_i
    end
    @interval = response['profile-update-interval'].to_i.clamp(1,168) if response['profile-update-interval'].to_s.match?(/\A\d{1,3}\z/)
  end

  def fetch_pair(src, clash = nil)
    url = URI(src.fetch('url'))
    params = URI.decode_www_form(url.query.to_s).reject { |k, _| %w[format mode fakeip strict].include?(k) }
    url.query = params.empty? ? nil : URI.encode_www_form(params)
    native = url.dup
    native.query = URI.encode_www_form(params + [%w[format singbox], %w[mode both], %w[fakeip 0], %w[strict 0]])
    clash ||= yaml(download(url))
    embedded = JSON.parse(download(native))
    [clash, embedded]
  end

  # Accept data for this subscription, never a remotely specified executable profile.
  def normalize(clash, raw, choices)
    obs = raw.fetch('outbounds')
    tags = obs.map { |o| o.fetch('tag') }
    groups = clash.fetch('proxy-groups')
    nodes = clash.fetch('proxies')
    rules = clash.fetch('rules')
    expected = (groups + nodes).map { |x| x.fetch('name') } + ['DIRECT']
    unless !nodes.empty? && !groups.empty? && !rules.empty? && tags.sort == expected.sort &&
           tags.uniq == tags && tags.all? { |t| t.size.between?(1, 250) && !t.match?(/[[:cntrl:]\/]/) }
      raise SyncError, '两种订阅的节点或分组不一致'
    end
    index = obs.map { |o| [o['tag'], o] }.to_h
    nodes.each do |n|
      ob = index.fetch(n['name'])
      # Packet encoding may only exist in the native response. Compare the
      # actual endpoint, credentials, transport, TLS and detour together.
      expected_node = NodeLinks.clash(n)
      if n.key?('packet-encoding')
        expected_node['packet_encoding'] = n['packet-encoding']
      elsif ob['type'] == 'vless' && %w[xudp packetaddr].include?(ob['packet_encoding'])
        expected_node['packet_encoding'] = ob['packet_encoding']
      end
      unless %w[vless shadowsocks].include?(ob['type']) && ob == expected_node
        raise SyncError, '两种订阅的节点、传输或链式转发不一致'
      end
    end
    raise SyncError, '无直连出口' unless index['DIRECT'] == {'type'=>'direct','tag'=>'DIRECT'}
    route = raw.fetch('route')
    selectors = groups.select { |g| g['type']=='select' }.map { |g| g.fetch('name') }
    check_rules(rules, route, selectors, magic_hosts(clash,raw.fetch('dns')))
    # Only reuse probe results for the same URL. sing-box indexes history by tag.
    seen = {}
    shadow = []
    info = groups.map do |g|
      tag = g.fetch('name')
      ob = index.fetch(tag)
      members = g.fetch('proxies')
      kind = g.fetch('type')
      expected_type = {'select'=>'selector', 'fallback'=>'urltest', 'url-test'=>'urltest'}.fetch(kind)
      unless ob['type'] == expected_type && ob['outbounds'] == members && !members.empty? && (members - tags).empty?
        raise SyncError, '策略组与订阅不一致'
      end
      meta = {'tag'=>tag, 'type'=>kind, 'members'=>members}
      if kind == 'fallback'
        meta['url'] = ob.fetch('url')
        meta['interval'] = g.fetch('interval', 60)
        ob.replace('type'=>'selector', 'tag'=>tag, 'outbounds'=>members)
      elsif kind == 'select'
        choice = choices[tag]
        ob['default'] = choice if members.include?(choice)
      end
      meta
    end
    # Keep separate histories for URL tests and ordered fallback probes.
    info.sort_by { |g| g['type'] == 'fallback' ? 1 : 0 }.each do |g|
      next if g['type'] == 'select'
      ob = index[g['tag']]
      url = g['url'] || ob.fetch('url')
      g['url'] = url
      raise SyncError, '不支持的探测地址' unless url.match?(%r{\Ahttps?://})
      probes = g['members'].map do |tag|
        seen[tag] ||= {}
        seen[tag][url] ||= begin
          if seen[tag].empty?
            tag
          else
            name = "_sb_#{shadow.length}"
            raise SyncError, '内部节点名称冲突' if index[name]
            shadow << index.fetch(tag).merge('tag'=>name)
            name
          end
        end
      end
      if g['type'] == 'fallback'
        g['probes'] = probes
      else
        ob['outbounds'] = probes
        g['probes'] = probes if probes != g['members']
      end
    end
    api = {'external_controller'=>'127.0.0.1:19097', 'secret'=>SecureRandom.hex(32), 'default_mode'=>'rule'}
    config = {
      'log'=>{'level'=>'error'}, 'dns'=>raw.fetch('dns'),
      'route'=>route, 'outbounds'=>obs + shadow,
      'inbounds'=>[
        {'type'=>'tun', 'tag'=>'tun-in', 'stack'=>'gvisor', 'address'=>['172.19.0.1/30'],
         'auto_route'=>true, 'strict_route'=>false},
        {'type'=>'mixed', 'tag'=>'mixed-in', 'listen'=>'127.0.0.1','listen_port'=>7897}
      ], 'experimental'=>{'clash_api'=>api}
    }
    deny_file_access(config)
    primary = route['rules'].find { |r| r['clash_mode'] == 'global' }
    meta = {'groups'=>info, 'primary'=>primary&.fetch('outbound'), 'nodeCount'=>nodes.size,
            'ruleCount'=>rules.size, 'updated'=>Time.now.to_i}
    [config, meta]
  end

  def deny_file_access(obj)
    case obj
    when Array then obj.each { |x| deny_file_access(x) }
    when Hash
      obj.each do |key, value|
        if key.match?(/path|file|command|plugin|certificate|private_key|download_path|external_ui|providers|script/i)
          raise SyncError, '订阅包含不支持的文件或程序设置'
        end
        deny_file_access(value)
      end
    end
  end

  # A SOCKS client may send an unqualified name without asking local DNS.
  # Only accept the same mapping in the YAML, DNS server and route prefix.
  def magic_hosts(clash,dns)
    servers = dns.fetch('servers').select { |s| s['type'] == 'hosts' }
    return {} if servers.empty? && clash['x-magic-dns'] != true
    hosts = clash['hosts']
    valid = clash['x-magic-dns'] == true && hosts.is_a?(Hash) && hosts.size.between?(1,256) &&
      hosts.all? do |name,addr|
        name.is_a?(String) && name != 'localhost' && name.match?(/\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/) &&
          addr.is_a?(String) && addr.match?(/\A100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}\z/) &&
          addr.split('.').all? { |n| n.to_i <= 255 && n.to_i.to_s == n }
      end
    unless valid && servers == [{'type'=>'hosts','tag'=>'tailnet-hosts','predefined'=>hosts.transform_values { |ip| [ip] }}] &&
           dns.fetch('rules').first == {'domain'=>hosts.keys.sort,'server'=>'tailnet-hosts'}
      raise SyncError, '两种订阅的内网主机名不一致'
    end
    hosts
  end

  # System actions can only precede user policy. A mode matcher anywhere
  # else, or an extra condition on a matching rule, changes its meaning.
  def policy_rules(native, selectors)
    pending = native.dup
    pending.shift if pending.first == {'action'=>'sniff'}
    if [{'action'=>'hijack-dns','protocol'=>'dns'}, {'action'=>'hijack-dns','protocol'=>['dns']}].include?(pending.first)
      pending.shift
    end
    seen = []
    while (rule = pending.first) && rule.key?('clash_mode')
      kind = rule['clash_mode']
      target = rule['outbound']
      expected = kind == 'direct' ? target == 'DIRECT' : kind == 'global' && selectors.include?(target)
      unless expected && !seen.include?(kind) && rule.fetch('action','route') == 'route' &&
             (rule.keys - %w[clash_mode outbound action]).empty?
        raise SyncError, '路由模式规则不一致'
      end
      seen << kind
      pending.shift
    end
    pending
  end

  def check_rules(rules, route, selectors = [], hosts = {})
    raise SyncError, '缺少最终分流' unless rules.last == "MATCH,#{route['final']}"
    # Adjacent entries may be compacted by the server. Check order and outbound for each.
    fields = {'SRC-PORT'=>'source_port','DST-PORT'=>'port','IP-CIDR'=>'ip_cidr',
              'DOMAIN'=>'domain','DOMAIN-SUFFIX'=>'domain_suffix','GEOSITE'=>'rule_set',
              'GEOIP'=>'rule_set', 'AND'=>'rules'}
    pending = policy_rules(route.fetch('rules'),selectors)
    hosts.keys.sort.each do |name|
      expected = {'action'=>'route-options','domain'=>[name],'override_address'=>hosts[name]}
      raise SyncError, '内网短名转发与 DNS 不一致' unless pending.shift == expected
    end
    rules[0...-1].each do |s|
      parts = s.delete_suffix(',no-resolve').split(',',-1)
      kind = parts.first
      wanted = parts.last
      r = pending.first
      raise SyncError, '分流规则缺失' unless r
      key = fields.fetch(kind) { raise SyncError, '不支持的规则类型' }
      matcher = if kind == 'AND'
                  %w[type mode rules]
                elsif kind == 'GEOIP' && r['ip_is_private'] == true
                  ['ip_is_private']
                else
                  [key]
                end
      decision = r.reject { |field,_| matcher.include?(field) }
      expected = wanted == 'REJECT' ? {'action'=>'reject'} : {'action'=>'route','outbound'=>wanted}
      unless (kind == 'AND' || parts.size == 3) && {'action'=>'route'}.merge(decision) == expected
        raise SyncError, '分流规则的条件或动作不一致'
      end
      if kind == 'AND'
        inner = s.delete_suffix(',no-resolve').delete_prefix('AND,(').delete_suffix("),#{wanted}")
        atoms = inner.split('),(').map { |atom| atom.delete_prefix('(').delete_suffix(')').split(',') }
        parts_map = fields.merge('DOMAIN-KEYWORD'=>'domain_keyword', 'NETWORK'=>'network')
        children = atoms.map do |type, val, *extra|
          raise SyncError, '组合规则含未知选项' unless extra.empty? || extra == ['no-resolve']
          field = parts_map.fetch(type)
          values = case field
                   when 'network' then [val.downcase]
                   when 'port', 'source_port' then val.split('/').map { |n| Integer(n) }
                   when 'rule_set' then ["#{type.downcase}-#{val.downcase}"]
                   else [val]
                   end
          { field => values }
        end
        unless r['type'] == 'logical' && r['mode'] == 'and' && r['rules'] == children && children.size >= 2
          raise SyncError, '组合规则不完整'
        end
        pending.shift
      elsif matcher == ['ip_is_private']
        raise SyncError, '私网规则不匹配' unless %w[private lan].include?(parts[1].downcase)
        pending.shift
      else
        vals = Array(r.fetch(key)).dup
        expected = case key
                   when 'port', 'source_port' then parts[1].split('/').map { |n| Integer(n) }
                   when 'rule_set' then ["#{kind.downcase}-#{parts[1].downcase}"]
                   else [parts[1]]
                   end
        raise SyncError, '规则内容不匹配' unless vals.shift(expected.size) == expected
        vals.empty? ? pending.shift : pending[0] = r.merge(key=>vals)
      end
    end
    raise SyncError, '存在额外分流规则' unless pending.empty?
  end

  def convert(src,mode,body)
    if mode != 'pair'
      body ||= download(URI(src.fetch('url')))
      converter = Portable.new(body,mode == 'nodes')
      begin
        config,meta = converter.parse
        return config,meta,converter.sets
      rescue SyncError
        # Only a remote, supported Clash profile may request a matching JSON
        # response. A failed check never turns a rule profile into nodes-only.
        raise unless mode == 'auto' && src['url'] && converter.pair_candidate
        candidate = converter.pair_candidate
      end
    end
    begin
      clash, raw = fetch_pair(src,candidate)
      config, meta = normalize(clash, raw, src.fetch('choices',{}))
    rescue JSON::ParserError, KeyError, TypeError, NoMethodError, SyncError
      raise unless candidate
      raise SyncError, '同源双格式校验未通过，未导入。可手动选择「仅节点」舍弃原规则'
    end
    src['mode'] = 'pair'
    meta['format'] = '双格式'
    [config,meta]
  end

  def snapshot(link: nil, mode: 'auto')
    @quota = @interval = nil
    input = link&.strip
    raise SyncError, '未知导入模式' unless %w[auto nodes pair online].include?(mode)
    raise SyncError, '订阅内容为空或超过 2 MiB' if input && (!input.valid_encoding? || !input.bytesize.between?(1,2097152))
    if input && !input.match?(%r{\Ahttps?://}i)
      raise SyncError, '双格式订阅需要 HTTPS 链接' if mode == 'pair'
      src = {'mode'=>'local'}
      body = input
    else
      src = input ? from_link(input,mode) : source
      raise SyncError, '本地配置无需下载，可直接替换内容' if src['mode'] == 'local'
      mode = src.fetch('mode','pair') # imported by 1.6 or earlier
    end
    config, meta, providers = convert(src,mode,body)
    unless config.key?('inbounds')
      config['inbounds'] = [
        {'type'=>'tun','tag'=>'tun-in','stack'=>'gvisor','address'=>['172.19.0.1/30'],'auto_route'=>true,'strict_route'=>false},
        {'type'=>'mixed','tag'=>'mixed-in','listen'=>'127.0.0.1','listen_port'=>7897}
      ]
      config['experimental'] = {'clash_api'=>{'external_controller'=>'127.0.0.1:19097','secret'=>SecureRandom.hex(32),'default_mode'=>'rule'}}
    end
    meta['local'] = src['mode'] == 'local'
    # The disconnected menu needs group choices, never node credentials or rules.
    meta['selectorDefaults'] = config.fetch('outbounds').each_with_object({}) do |o, defaults|
      defaults[o['tag']] = o['default'] if o['type'] == 'selector' && o['default'].is_a?(String)
    end
    meta['quota'] = @quota unless @quota.to_h.empty?
    meta['refreshHours'] = @interval if @interval
    id = SecureRandom.hex(12)
    dir = File.join(@root, id)
    Dir.mkdir(dir, 0700)
    sets = config.fetch('route').fetch('rule_set')
    meta['ruleFiles'] = {}
    if providers && !providers.empty?
      providers.stage(@core,dir,sets,meta,mode=='online',RuleFiles.new(active_snapshot)) do |uri,etag|
        download(uri,provider:true,etag:etag)
      end
    elsif !sets.empty?
      meta['ruleFiles'] = RuleFiles.new(active_snapshot).stage(sets,dir) do |uri,etag|
        download(uri,rules:true,etag:etag)
      end
    end
    if mode=='online' && !meta['local']
      # A refresh can temporarily switch to inline lists. Remember the user's
      # choice, but don't grant future downloads on an unrelated first import.
      src['mode'] = 'auto' if input && meta.dig('ruleSets','remote').to_i.zero?
      meta['onlineRules'] = true if src['mode']=='online'
    end
    %w[profile meta].zip([config,meta]).each do |name,obj|
      File.open(File.join(dir,name+'.json'),'wx',0600) { |f| f.write(JSON.generate(obj)) }
    end
    ok = system(@core, 'check', '-c', 'profile.json', chdir: dir, out: File::NULL, err: File::NULL)
    raise SyncError, 'sing-box 未通过配置检查' unless ok
    atomic(File.join(id,'source.json'),src)
    committed = true
    puts id
  ensure
    FileUtils.remove_entry_secure(dir) if !committed && dir && File.directory?(dir)
  end
end

if $PROGRAM_NAME == __FILE__
  File.umask(0077)
  Thread.report_on_exception = false
  begin
    Timeout.timeout(55) do
      link = STDIN.read(2097153).to_s.force_encoding('UTF-8') if ARGV[2] == '--stdin'
      Subscription.new(ARGV.fetch(1), ARGV.fetch(0)).snapshot(link:link,mode:ARGV[3] || 'auto')
    end
  rescue SyncError => e
    puts e.message
    exit 1
  rescue StandardError => e
    warn e.class.name
    puts '更新失败，请检查网络和订阅格式'
    exit 1
  end
end
