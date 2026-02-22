const puppeteer = require('puppeteer');

(async () => {
    const browser = await puppeteer.launch({
        headless: 'new',
        args: ['--no-sandbox', '--disable-setuid-sandbox']
    });
    const page = await browser.newPage();
    await page.setViewport({ width: 430, height: 932, deviceScaleFactor: 2 });
    
    await page.goto('file:///root/.openclaw/workspace/AgentChat/Prototype/rich-media.html', { waitUntil: 'networkidle0' });
    
    // 滚动到顶部再截图
    await page.evaluate(() => window.scrollTo(0, 0));
    await new Promise(r => setTimeout(r, 500));
    
    await page.screenshot({ path: '/root/.openclaw/workspace/AgentChat/Prototype/rich-media.png', fullPage: false });
    
    await browser.close();
    console.log('Screenshot saved');
})();