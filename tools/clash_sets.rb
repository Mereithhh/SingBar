# frozen_string_literal: true
require 'ipaddr'

# Compile once per referenced provider, never once per rule. Only the generated
# SRS and its local descriptor survive in a snapshot. No subscription paths,
# custom headers or arbitrary expressions are passed through to the core.
class ClashSets
  MAX_ENTRIES = 100_000
  MAX_BYTES = 8 * 1024 * 1024
  MAX_WILDCARDS = 128
  def initialize(providers)
    raise SyncError, 'Clash 规则集列表格式错误' unless providers.is_a?(Hash)
    @providers = providers
    @used = {}
    @entries = @bytes = @remote = @wildcards = 0
  end

  def reference(tag,option)
    raise SyncError, '找不到对应的 Clash 规则集' unless @providers.key?(tag)
    raise SyncError, '规则集名称无效' unless tag.bytesize.between?(1,160) && !tag.match?(/[[:cntrl:]\/\\]/)
    # Every reference to a set containing IPs must disable implicit DNS.
    @used[tag] = @used.fetch(tag,true) && option == 'no-resolve'
    raise SyncError, '最多支持 32 个规则集' if @used.size > 32
  end

  def empty?
    @used.empty?
  end

  def prepare(tag,online)
    p = @providers[tag]
    raise SyncError, '规则集行为不支持' unless p.is_a?(Hash) && %w[domain ipcidr classical].include?(p['behavior'])
    if p['behavior']=='ipcidr' && !@used[tag]
      raise SyncError, '含 IP 的 RULE-SET 需要 no-resolve，避免改变域名解析方式'
    end
    case p['type']
    when 'inline'
      raise SyncError, '内嵌规则集只支持 payload 列表' unless (p.keys-%w[type behavior payload]).empty? && p['payload'].is_a?(Array)
    when 'http'
      raise SyncError, '配置引用外部规则。信任该来源时可选「在线规则」重新预览' unless online
      raise SyncError, '在线规则只支持 YAML 和 text，不支持代理、自定义请求头或 MRS' unless
        (p.keys-%w[type behavior format path url interval]).empty? && %w[yaml text].include?(p.fetch('format','yaml'))
      # Mihomo's path is only a cache location. Never open it here.
      raise SyncError, '规则集需要公网 HTTPS 直链' unless p['url'].is_a?(String) && p['url'].bytesize.between?(1,4096) &&
        !p['url'].match?(/[[:space:][:cntrl:]]/)
      uri = URI(p['url'])
      raise SyncError, '规则集需要公网 HTTPS 直链' unless uri.is_a?(URI::HTTPS) && uri.host && !uri.userinfo && !uri.fragment
      uri
    else
      raise SyncError, '只支持内嵌或 HTTPS 规则集，不读取配置引用的本机文件'
    end
  rescue URI::InvalidURIError
    raise SyncError, '规则集地址无效'
  end

  def decode(raw,format)
    @bytes += raw.bytesize
    raise SyncError, '在线规则合计超过 8 MiB' if @bytes > MAX_BYTES
    raise SyncError, '规则集需要 UTF-8 文本' unless raw.valid_encoding?
    text = raw.sub(/\A\uFEFF/,'')
    if format == 'text'
      lines = []
      text.each_line do |line|
        item = line.strip
        next if item.empty? || item.start_with?('#','//')
        lines << item
        raise SyncError, '规则集条目过多' if lines.size > MAX_ENTRIES
      end
      return lines
    end
    doc = YAML.safe_load(text,permitted_classes:[],aliases:false)
    raise SyncError, '规则集需要 YAML payload 列表' unless doc.is_a?(Hash) && doc['payload'].is_a?(Array)
    doc['payload']
  rescue Psych::Exception
    raise SyncError, '规则集 YAML 无效或含引用'
  end

  def domain(name)
    raise ArgumentError unless name.bytesize <= 253 && name.split('.',-1).all? { |s| s.match?(/\A[a-zA-Z0-9_-]{1,63}\z/) }
    name.downcase
  end

  def match(item,behavior)
    raise ArgumentError unless item.is_a?(String) && item.bytesize.between?(1,512) && !item.match?(/[[:cntrl:]]/)
    case behavior
    when 'domain'
      return ['domain_suffix',domain(item[2..-1])] if item.start_with?('+.')
      return ['domain_suffix','.'+domain(item[1..-1])] if item.start_with?('.')
      if item.start_with?('*.')
        # A single label only. Never interpolate unvalidated regex input.
        @wildcards += 1
        raise SyncError, '单层通配域名（*.）合计最多 128 条' if @wildcards > MAX_WILDCARDS
        suffix = domain(item[2..-1]).split('.').join('\.')
        return ['domain_regex','(?i)^[^.]+\.' + suffix + '$']
      end
      return ['domain',domain(item)]
    when 'ipcidr'
      kind, value = 'IP-CIDR', item
    when 'classical'
      kind,value,*extra = item.split(',',-1).map(&:strip)
      raise ArgumentError unless value && !value.empty? && extra.empty?
    end
    key = Portable::MATCH.fetch(kind)
    case key
    when 'domain','domain_suffix'
      value = domain(value)
    when 'domain_keyword'
      raise ArgumentError unless value.match?(/\A[a-zA-Z0-9_.-]+\z/)
      value = value.downcase
    when 'ip_cidr'
      raise ArgumentError unless value.match?(/\A[0-9a-fA-F:.]+\/[0-9]{1,3}\z/)
      IPAddr.new(value)
    when 'port','source_port'
      raise ArgumentError unless value.match?(/\A[1-9]\d{0,4}\z/) && value.to_i <= 65535
      value = value.to_i
    when 'network'
      value = value.downcase
      raise ArgumentError unless %w[tcp udp].include?(value)
    end
    [key,value]
  end

  def convert(items,behavior,no_resolve)
    raise SyncError, '规则集为空' if items.empty?
    @entries += items.size
    raise SyncError, '规则集合计超过 10 万条' if @entries > MAX_ENTRIES
    buckets = {}
    items.each_with_index do |item,index|
      begin
        key,value = match(item,behavior)
        (buckets[key] ||= []) << value
      rescue KeyError, ArgumentError, IPAddr::Error
        raise SyncError, "第 #{index+1} 条不支持或格式错误"
      end
    end
    raise SyncError, '含 IP 的 RULE-SET 需要 no-resolve，避免改变域名解析方式' if buckets['ip_cidr'] && !no_resolve
    # One headless rule per field keeps the OR semantics of classical lists.
    {'version'=>3,'rules'=>buckets.map { |key,values| {key=>values} }}
  end

  def compile(core,dir,index,source)
    file = "rules-#{index}.srs"
    input = File.join(dir,'input.json')
    File.open(input,'wx',0600) { |f| f.write(JSON.generate(source)) }
    ok = system(core,'rule-set','compile','input.json','-o',file,chdir:dir,out:File::NULL,err:File::NULL)
    result = File.join(dir,file)
    raise SyncError, '内核无法编译该规则集' unless ok && File.file?(result) && File.size(result) <= RuleFiles::LIMIT &&
      File.binread(result,3)=='SRS'
    File.chmod(0600,result)
    file
  ensure
    FileUtils.rm_f(input) if input
  end

  # A validator only applies to this interpretation of the original bytes.
  # Bump the schema when conversion semantics change. The URL stays out of meta.
  def fetch(uri,provider,no_resolve,cache)
    key = Digest::SHA256.hexdigest(JSON.generate(['clash-1',uri.to_s,provider['behavior'],provider.fetch('format','yaml'),no_resolve]))
    bytes,etag,record = cache.cached(key)
    etag = nil unless record && %w[entries wildcards size].all? { |k| record[k].is_a?(Integer) && record[k]>=0 }
    raw,tag = yield(uri,etag)
    if raw
      previous = @wildcards
      items = decode(raw,provider.fetch('format','yaml'))
      data = convert(items,provider['behavior'],no_resolve)
      record = {'entries'=>items.size,'wildcards'=>@wildcards-previous,'size'=>raw.bytesize,'etag'=>tag}
      return [data,nil,key,record]
    end
    raise SyncError, '在线规则缓存无效' unless bytes && etag
    @entries += record['entries']
    @wildcards += record['wildcards']
    @bytes += record['size']
    raise SyncError, '规则集超过容量限制' if @entries > MAX_ENTRIES || @wildcards > MAX_WILDCARDS || @bytes > MAX_BYTES
    [nil,bytes,key,record]
  end

  def stage(core,dir,sets,meta,online,cache,&download)
    prepared = @used.keys.map { |tag| prepare(tag,online) }
    @used.each_with_index do |(tag,no_resolve),i|
      begin
        provider = @providers[tag]
        if prepared[i]
          @remote += 1
          data,bytes,key,record = fetch(prepared[i],provider,no_resolve,cache,&download)
        else
          data = convert(provider['payload'],provider['behavior'],no_resolve)
        end
        if bytes
          file = "rules-#{i}.srs"
          File.open(File.join(dir,file),'wx',0600) { |f| f.write(bytes) }
        else
          file = compile(core,dir,i,data)
        end
        if record && cache.valid_tag?(record['etag'])
          meta['ruleFiles'][key] = record.merge('index'=>i,'digest'=>Digest::SHA256.file(File.join(dir,file)).hexdigest)
        end
        sets << {'type'=>'local','tag'=>tag,'format'=>'binary','path'=>file}
      rescue SyncError => e
        raise SyncError, "第 #{i+1} 个规则集：#{e.message}"
      end
    end
    meta['ruleSets'] = {'count'=>sets.length,'entries'=>@entries,'remote'=>@remote}
  end
end
