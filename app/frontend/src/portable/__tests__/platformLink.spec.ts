import { describe, expect, it } from 'vitest'
import { platformLogin } from '../platformLink'

const viewer = 'http://127.0.0.1:17874'

describe('本地版打开已有平台', () => {
  it('仅使用首页来源打开原登录页', () => {
    expect(platformLogin(' https://fleet.example.org/ ', viewer)).toBe('https://fleet.example.org/login')
    expect(platformLogin('http://127.0.0.1:5174/login', viewer)).toBe('http://127.0.0.1:5174/login')
  })
  it.each(['', viewer, viewer + '/login', 'file:///a', 'javascript:alert(1)', '//example.org',
    'https://a:b@example.org/', 'https://a?token=x', 'http://a/#x', 'http://a/api', 'http://a:0',
    'http://a:99999', 'https://a b'])('拒绝无效地址或带敏感信息的地址 %s', value => {
    expect(platformLogin(value, viewer)).toBeUndefined()
  })
})
