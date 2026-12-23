# frozen_string_literal: true
require 'base64'
require 'uri'

# Build a small, explicit set of outbound fields. Do not pass arbitrary URI
# options or proxy-provider instructions to the executable.
module NodeLinks
  module_function

  def base64(text)
    src = text.delete(" \t\r\n").tr('-_', '+/')
    raise ArgumentError if src.empty? || src.length % 4 == 1
    Base64.strict_decode64(src + '=' * ((-src.length) % 4)).force_encoding('UTF-8').tap do |value|
      raise ArgumentError unless value.valid_encoding?
    end
  end

  def decode(value)
    URI::DEFAULT_PARSER.unescape(value.to_s).force_encoding('UTF-8')
  end

  def parse(text)
    src = text.strip
    src = base64(src) unless src.include?('://')
    lines = src.lines.map(&:strip).reject { |line| line.empty? || line.start_with?('#') }
    raise SyncError, '节点列表为空或超过限制' unless lines.size.between?(1,500)
    lines.each_with_index.map do |line,i|
      begin
        scheme, data = line.split('://',2)
        raise ArgumentError unless data
        node = scheme == 'vmess' ? vmess(data) : uri_node(scheme,data)
        node['tag'] = "#{node['type'].upcase} #{i+1}" if node['tag'].to_s.empty?
        node
      rescue SyncError => e
        raise SyncError, "第 #{i+1} 行：#{e.message}"
      rescue StandardError
        raise SyncError, "第 #{i+1} 行的节点链接格式不正确"
      end
    end
  rescue ArgumentError
    raise SyncError, '未识别内容，请粘贴订阅或完整节点链接'
  end

  def uri_node(scheme,data)
    scheme = 'hysteria2' if scheme == 'hy2'
    raise SyncError, '不支持此协议' unless %w[ss vless trojan tuic hysteria2].include?(scheme)
    main, fragment = data.split('#',2)
    authority, query = main.split('?',2)
    params = URI.decode_www_form(query.to_s)
    q = params.to_h
    raise SyncError, '链接含重复参数' if q.size != params.size
    authority = base64(authority) if scheme == 'ss' && !authority.include?('@')
    user, _, address = authority.rpartition('@')
    endpoint = URI("https://#{address}")
    raise ArgumentError unless endpoint.hostname && !user.empty? && !endpoint.userinfo && %w[/].include?(endpoint.path.empty? ? '/' : endpoint.path)
    node = {'tag'=>decode(fragment), 'server'=>endpoint.hostname, 'server_port'=>endpoint.port, 'type'=>scheme}
    auth = decode(user)
    if scheme == 'ss'
      raise SyncError, '不支持 Shadowsocks 插件' if q['plugin']
      method, password = (auth.include?(':') ? auth : base64(auth)).split(':',2)
      raise ArgumentError if method.to_s.empty? || password.to_s.empty?
      return node.merge('type'=>'shadowsocks','method'=>method,'password'=>password)
    end
    if scheme == 'tuic'
      node['uuid'], node['password'] = auth.split(':',2)
      node['congestion_control'] = q['congestion_control'] if q['congestion_control']
    elsif scheme == 'vless'
      node['uuid'] = auth
      node['flow'] = q['flow'] unless q['flow'].to_s.empty?
      raise SyncError, '不支持此 VLESS 加密选项' unless [nil,'none',''].include?(q['encryption'])
    else
      node['password'] = auth
    end
    raise SyncError, '不支持此混淆参数' if q['obfs']
    raise SyncError, '此节点要求跳过证书验证' if %w[allowInsecure insecure skip-cert-verify].any? { |k| %w[1 true].include?(q[k].to_s.downcase) }
    security = q['security'] || (scheme == 'vless' ? 'none' : 'tls')
    raise SyncError, '未知的 TLS 模式' unless %w[none tls reality].include?(security)
    secure(node,q['sni'] || q['peer'],q['alpn'],q['fp'],security == 'reality' ? q.fetch('pbk') : nil,q['sid']) if security != 'none'
    transport(node,q['type'],q['path'],q['host'],q['serviceName'])
  end

  def vmess(data)
    v = JSON.parse(base64(data))
    node = {'type'=>'vmess','tag'=>v['ps'],'uuid'=>v.fetch('id'),'server'=>v.fetch('add'),
            'server_port'=>Integer(v.fetch('port')),'security'=>v['scy'] || 'auto','alter_id'=>v.fetch('aid',0).to_i}
    raise SyncError, '不支持此 VMess 伪装类型' unless [nil,'','none','gun'].include?(v['type'])
    secure(node,v['sni'] || v['host'],v['alpn'],v['fp']) if v['tls'] == 'tls'
    transport(node,v['net'],v['path'],v['host'],v['path'])
  end

  def secure(node,sni,alpn,fp,key=nil,short=nil)
    tls = {'enabled'=>true}
    tls['server_name'] = sni unless sni.to_s.empty?
    tls['alpn'] = alpn.is_a?(Array) ? alpn : alpn.split(',') unless alpn.to_s.empty?
    tls['utls'] = {'enabled'=>true,'fingerprint'=>fp} unless fp.to_s.empty?
    if key
      tls['reality'] = {'enabled'=>true,'public_key'=>key,'short_id'=>short.to_s}
      tls['utls'] ||= {'enabled'=>true,'fingerprint'=>'chrome'}
    end
    node['tls'] = tls
  end

  def transport(node,type,path,host,service)
    case type
    when nil,'','tcp','raw'
    when 'ws'
      node['transport'] = {'type'=>'ws','path'=>path.to_s.empty? ? '/' : path}
      node['transport']['headers'] = {'Host'=>host} unless host.to_s.empty?
    when 'grpc'
      node['transport'] = {'type'=>'grpc','service_name'=>service.to_s}
    else
      raise SyncError, '暂不支持此传输方式'
    end
    node
  end

  def clash(p)
    type = {'ss'=>'shadowsocks','hy2'=>'hysteria2'}.fetch(p['type'],p['type'])
    node = {'type'=>type,'tag'=>p.fetch('name'),'server'=>p.fetch('server'),'server_port'=>Integer(p.fetch('port'))}
    raise SyncError, '不支持此协议' unless %w[vless vmess shadowsocks trojan tuic hysteria2].include?(type)
    raise SyncError, '不支持插件或混淆' if p['plugin'] || p['obfs'] || p['smux']&.fetch('enabled',false) || p['ports']
    if p['ws-opts'] && (!(p['ws-opts'].keys-%w[path headers]).empty? || !(p['ws-opts'].fetch('headers',{}).keys-['Host']).empty?)
      raise SyncError, '不支持此 WebSocket 选项'
    end
    raise SyncError, '此节点要求跳过证书验证' if p['skip-cert-verify'] == true
    %w[uuid password flow].each { |key| node[key] = p[key] if p[key] }
    node['network'] = 'tcp' if p['udp'] == false
    node['method'] = p.fetch('cipher') if type == 'shadowsocks'
    node['detour'] = p['dialer-proxy'] if p['dialer-proxy']
    if type == 'vmess'
      node['security'] = p.fetch('cipher','auto')
      node['alter_id'] = p.fetch('alterId',0).to_i
    end
    node['congestion_control'] = p['congestion-controller'] if type == 'tuic' && p['congestion-controller']
    reality = p['reality-opts']
    if p['tls'] || reality || %w[trojan tuic hysteria2].include?(type)
      secure(node,p['servername'] || p['sni'],p['alpn'],p['client-fingerprint'],reality&.fetch('public-key'),reality&.fetch('short-id',''))
    end
    transport(node,p['network'],p.dig('ws-opts','path'),p.dig('ws-opts','headers','Host'),p.dig('grpc-opts','grpc-service-name'))
  end
end
