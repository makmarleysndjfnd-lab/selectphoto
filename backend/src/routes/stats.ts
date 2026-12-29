import { Router, Response } from 'express';
import { prisma } from '../services/prisma';
import { authenticateToken, AuthRequest } from '../middleware/authMiddleware';
import { requireCompanyFeature } from '../middleware/companyFeatureMiddleware';
import { translatePaymentMethodPt } from '../services/buyerConfirmationService';
import { getOpenAdvancesStatsSummary } from '../services/staffAdvanceService';
import { getSaleNetValue, isSaleCancelled } from '../utils/saleNetHelper';
import { getCompanyOperationalConfig } from '../services/companyOperationalConfigService';
import { buildConfirmedSaleWhere } from '../utils/confirmedSaleFilter';

const router = Router();


const getOpenAIClient = () => {
  const apiKey = process.env.OPENAI_API_KEY;
  if (!apiKey || typeof apiKey !== 'string' || !apiKey.trim()) return null;
  try {
    const OpenAI = require('openai');
    return new OpenAI({ apiKey: apiKey.trim() });
  } catch (e) {
    console.error('Error initializing OpenAI client:', e);
    return null;
  }
};

// GET /api/stats/books — todas as métricas do BI de Books
router.get('/books', authenticateToken, requireCompanyFeature('estatisticasBi'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Sem empresa associada' });

    const statsOpCfg = await getCompanyOperationalConfig(companyId);
    const { from, to, city, event } = req.query;
    const dateFilter: any = {};
    if (from) dateFilter.gte = new Date(from as string);
    if (to) dateFilter.lte = new Date(to as string);
    const saleWhere: any = {
      ...buildConfirmedSaleWhere(companyId, statsOpCfg.requireSaleReceiptPhoto !== false),
    };
    if (Object.keys(dateFilter).length) saleWhere.date = dateFilter;
    if (city && String(city).trim()) saleWhere.city = String(city).trim();
    if (event && String(event).trim()) {
      saleWhere.client = { event: String(event).trim() };
    }

    // Carregar vendas ativas uma única vez e calcular sempre pelo valor líquido efetivo (Etapa 24)
    const activeSalesRaw = await prisma.sale.findMany({
      where: saleWhere,
      select: {
        id: true,
        clientId: true,
        sellerId: true,
        value: true,
        saleStatus: true,
        status: true,
        paymentStatus: true,
        refundedAmountCents: true,
        city: true,
        date: true,
        paymentMethod: true,
        client: {
          select: {
            id: true,
            name: true,
            city: true,
            createdAt: true,
            event: true,
            photographerId: true,
          },
        },
      },
    });
    const activeSales = activeSalesRaw.filter((s) => !isSaleCancelled(s));

    // 1. Ranking de Clientes
    let rankingClientes: any[] = [];
    try {
      const byClient = new Map<string, { count: number; total: number; client: any }>();
      for (const s of activeSales) {
        const net = getSaleNetValue(s);
        const cur = byClient.get(s.clientId) || { count: 0, total: 0, client: s.client };
        cur.count += 1;
        cur.total += net;
        byClient.set(s.clientId, cur);
      }
      const sorted = Array.from(byClient.entries()).sort((a, b) => b[1].total - a[1].total).slice(0, 15);
      rankingClientes = sorted.map(([clientId, d]) => ({
        clientId,
        name: d.client?.name ?? 'Desconhecido',
        city: d.client?.city ?? '',
        since: d.client?.createdAt?.getFullYear() ?? null,
        books: d.count,
        totalValue: Math.round(d.total * 100) / 100,
      }));
    } catch (e) {
      console.error('Error in rankingClientes:', e);
    }

    // 2. Ranking por Cidade
    let rankingCidades: any[] = [];
    try {
      const byCity = new Map<string, { count: number; total: number }>();
      for (const s of activeSales) {
        const cName = s.city || 'Sem Cidade';
        const net = getSaleNetValue(s);
        const cur = byCity.get(cName) || { count: 0, total: 0 };
        cur.count += 1;
        cur.total += net;
        byCity.set(cName, cur);
      }
      const clientsByCity = await prisma.client.groupBy({
        by: ['city'],
        where: { companyId },
        _count: { id: true },
      });
      const clientCityMap = Object.fromEntries(clientsByCity.map(c => [c.city ?? '', c._count.id]));
      rankingCidades = Array.from(byCity.entries())
        .sort((a, b) => b[1].total - a[1].total)
        .map(([cName, d]) => ({
          city: cName,
          books: d.count,
          faturamento: Math.round(d.total * 100) / 100,
          ticketMedio: d.count > 0 ? Math.round((d.total / d.count) * 100) / 100 : 0,
          totalClientes: clientCityMap[cName] ?? 0,
          conversao: clientCityMap[cName]
            ? Math.round((d.count / clientCityMap[cName]) * 10000) / 100
            : 0,
        }));
    } catch (e) {
      console.error('Error in rankingCidades:', e);
    }

    // 3. Analise de Criancas
    let analiseChildrens: any = { totalChildrenInSales: 0, idadeRanking: [], topNomes: [], faixaEtariaLucrativa: null };
    try {
      const soldClientIds = Array.from(new Set(activeSales.map(s => s.clientId)));
      const children = soldClientIds.length
        ? await prisma.child.findMany({
            where: { clientId: { in: soldClientIds } },
            select: { name: true, age: true },
          })
        : [];
      const ageMap: Record<number, number> = {};
      const nameCount: Record<string, number> = {};
      children.forEach(c => {
        if (c.age != null) ageMap[c.age] = (ageMap[c.age] ?? 0) + 1;
        if (c.name) {
          const first = c.name.split(' ')[0];
          nameCount[first] = (nameCount[first] ?? 0) + 1;
        }
      });
      const topNomes = Object.entries(nameCount).sort((a, b) => b[1] - a[1]).slice(0, 10).map(([nome, count]) => ({ nome, count }));
      const idadeRanking = Object.entries(ageMap).map(([age, count]) => ({ idade: parseInt(age), count })).sort((a, b) => b.count - a.count);
      analiseChildrens = { totalChildrenInSales: children.length, idadeRanking, topNomes, faixaEtariaLucrativa: idadeRanking[0] ?? null };
    } catch (e) {
      console.error('Error in analiseChildrens:', e);
    }

    // 4. Ranking de Eventos
    let rankingEventos: any[] = [];
    try {
      const eventAgg: Record<string, { books: number; faturamento: number }> = {};
      activeSales.forEach(s => {
        const ev = s.client?.event ?? 'Sem Evento';
        if (!eventAgg[ev]) eventAgg[ev] = { books: 0, faturamento: 0 };
        eventAgg[ev].books++;
        eventAgg[ev].faturamento += getSaleNetValue(s);
      });
      rankingEventos = Object.entries(eventAgg).map(([evName, d]) => ({
        event: evName, books: d.books,
        faturamento: Math.round(d.faturamento * 100) / 100,
        ticketMedio: d.books > 0 ? Math.round((d.faturamento / d.books) * 100) / 100 : 0,
      })).sort((a, b) => b.faturamento - a.faturamento);
    } catch (e) {
      console.error('Error in rankingEventos:', e);
    }

    // 5. Analise de Valores
    let analiseValores: any = { ticketMedio: 0, valorMaximo: 0, valorMinimo: 0, faturamentoTotal: 0, totalVendas: 0 };
    try {
      const netVals = activeSales.map((s) => getSaleNetValue(s));
      const totalVendas = netVals.length;
      const sumVal = netVals.reduce((acc, v) => acc + v, 0);
      analiseValores = {
        ticketMedio: totalVendas > 0 ? Math.round((sumVal / totalVendas) * 100) / 100 : 0,
        valorMaximo: totalVendas > 0 ? Math.max(...netVals) : 0,
        valorMinimo: totalVendas > 0 ? Math.min(...netVals) : 0,
        faturamentoTotal: Math.round(sumVal * 100) / 100,
        totalVendas,
      };
    } catch (e) {
      console.error('Error in analiseValores:', e);
    }

    // 6. Analise de Horarios
    let analiseHorarios: any = { porHora: [], porDiaSemana: [], porMes: [], porSemanaDoMes: [], melhorDia: 'N/A', melhorHora: 0 };
    try {
      const weekDayNames = ['Dom', 'Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sab'];
      const monthNames = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];
      const hourAgg: Record<number, number> = {};
      const weekdayAgg: Record<number, number> = {};
      const monthAgg: Record<number, number> = {};
      const weekOfMonthAgg: Record<number, number> = {};
      activeSales.forEach(s => {
        if (!s.date) return;
        const br = new Date(new Date(s.date).getTime() - 3 * 60 * 60 * 1000);
        hourAgg[br.getUTCHours()] = (hourAgg[br.getUTCHours()] ?? 0) + 1;
        weekdayAgg[br.getUTCDay()] = (weekdayAgg[br.getUTCDay()] ?? 0) + 1;
        monthAgg[br.getUTCMonth()] = (monthAgg[br.getUTCMonth()] ?? 0) + 1;
        const wom = Math.ceil(br.getUTCDate() / 7);
        weekOfMonthAgg[wom] = (weekOfMonthAgg[wom] ?? 0) + 1;
      });
      const bestDay = Object.entries(weekdayAgg).sort((a, b) => b[1] - a[1])[0];
      const bestHour = Object.entries(hourAgg).sort((a, b) => b[1] - a[1])[0];
      analiseHorarios = {
        porHora: Object.entries(hourAgg).map(([h, c]) => ({ hora: parseInt(h), count: c })).sort((a, b) => a.hora - b.hora),
        porDiaSemana: Object.entries(weekdayAgg).map(([d, c]) => ({ dia: weekDayNames[parseInt(d)], count: c })),
        porMes: Object.entries(monthAgg).map(([m, c]) => ({ mes: monthNames[parseInt(m)], count: c })),
        porSemanaDoMes: Object.entries(weekOfMonthAgg).map(([w, c]) => ({ semana: w + 'a Semana', count: c })),
        melhorDia: bestDay ? weekDayNames[parseInt(bestDay[0])] : 'N/A',
        melhorHora: bestHour ? parseInt(bestHour[0]) : 0,
      };
    } catch (e) {
      console.error('Error in analiseHorarios:', e);
    }

    // 7. Ranking de Vendedores
    let rankingVendedores: any[] = [];
    try {
      const sellerAgg = new Map<string, { count: number; total: number }>();
      for (const s of activeSales) {
        const cur = sellerAgg.get(s.sellerId) || { count: 0, total: 0 };
        cur.count += 1;
        cur.total += getSaleNetValue(s);
        sellerAgg.set(s.sellerId, cur);
      }
      const salesBySeller = Array.from(sellerAgg.entries()).sort((a, b) => b[1].total - a[1].total);
      const sellerIds = salesBySeller.map(([sid]) => sid);
      const sellersInfo = sellerIds.length
        ? await prisma.user.findMany({ where: { id: { in: sellerIds } }, select: { id: true, name: true } })
        : [];
      const sellerInfoMap = Object.fromEntries(sellersInfo.map(u => [u.id, u.name]));
      const clientsBySeller = sellerIds.length
        ? await prisma.client.groupBy({
            by: ['assignedSellerId'], where: { companyId, assignedSellerId: { in: sellerIds } }, _count: { id: true },
          })
        : [];
      const clientSellerMap = Object.fromEntries(clientsBySeller.map(c => [c.assignedSellerId ?? '', c._count.id]));
      rankingVendedores = salesBySeller.map(([sid, d]) => ({
        sellerId: sid, name: sellerInfoMap[sid] ?? 'Desconhecido',
        books: d.count,
        faturamento: Math.round(d.total * 100) / 100,
        ticketMedio: d.count > 0 ? Math.round((d.total / d.count) * 100) / 100 : 0,
        clientesAtribuidos: clientSellerMap[sid] ?? 0,
        conversao: clientSellerMap[sid] ? Math.round((d.count / clientSellerMap[sid]) * 10000) / 100 : 0,
      }));
    } catch (e) {
      console.error('Error in rankingVendedores:', e);
    }

    // 8. Ranking de Fotografos
    let rankingFotografos: any[] = [];
    try {
      const allClientsPhotog = await prisma.client.findMany({ where: { companyId }, select: { photographerId: true } });
      const photogValueAgg: Record<string, { count: number; sum: number }> = {};
      activeSales.forEach(s => {
        const pid = s.client?.photographerId;
        if (!pid) return;
        if (!photogValueAgg[pid]) photogValueAgg[pid] = { count: 0, sum: 0 };
        photogValueAgg[pid].count++;
        photogValueAgg[pid].sum += getSaleNetValue(s);
      });
      const photogIds = Object.keys(photogValueAgg);
      const photogInfo = photogIds.length
        ? await prisma.user.findMany({ where: { id: { in: photogIds } }, select: { id: true, name: true } })
        : [];
      const photogInfoMap = Object.fromEntries(photogInfo.map(u => [u.id, u.name]));
      const allClientPhotogMap: Record<string, number> = {};
      allClientsPhotog.forEach(c => {
        if (c.photographerId) {
          allClientPhotogMap[c.photographerId] = (allClientPhotogMap[c.photographerId] ?? 0) + 1;
        }
      });
      rankingFotografos = photogIds.map(pid => ({
        photographerId: pid, name: photogInfoMap[pid] ?? 'Desconhecido',
        booksVendidos: photogValueAgg[pid].count,
        valorMedio: Math.round((photogValueAgg[pid].sum / photogValueAgg[pid].count) * 100) / 100,
        totalFichas: allClientPhotogMap[pid] ?? 0,
        conversao: allClientPhotogMap[pid] ? Math.round((photogValueAgg[pid].count / allClientPhotogMap[pid]) * 10000) / 100 : 0,
      })).sort((a, b) => b.booksVendidos - a.booksVendidos);
    } catch (e) {
      console.error('Error in rankingFotografos:', e);
    }

    // 9. Formas de Pagamento
    let formasPagamento: any[] = [];
    try {
      const pmAgg = new Map<string, { count: number; value: number }>();
      for (const s of activeSales) {
        const m = s.paymentMethod || 'DINHEIRO';
        const cur = pmAgg.get(m) || { count: 0, value: 0 };
        cur.count += 1;
        cur.value += getSaleNetValue(s);
        pmAgg.set(m, cur);
      }
      const salesByPayment = Array.from(pmAgg.entries()).sort((a, b) => b[1].count - a[1].count);
      const totalSaleCount = salesByPayment.reduce((a, b) => a + b[1].count, 0);
      formasPagamento = salesByPayment.map(([method, d]) => ({
        method,
        methodLabel: translatePaymentMethodPt(method),
        count: d.count,
        value: Math.round(d.value * 100) / 100,
        percentual: totalSaleCount > 0 ? Math.round((d.count / totalSaleCount) * 10000) / 100 : 0,
      }));
    } catch (e) {
      console.error('Error in formasPagamento:', e);
    }

    // 10. Avaliacoes Reais da Equipe (Vendedor, Contato e Fotografo)
    let avaliacoesEquipe: any = {
      resumoGeral: {
        vendedor: { media: null, totalAvaliacoes: 0 },
        contato: { media: null, totalAvaliacoes: 0 },
        fotografo: { media: null, totalAvaliacoes: 0 },
      },
      porVendedor: [],
      porContato: [],
      porFotografo: [],
    };
    try {
      const confSaleFilter: any = {};
      if (city && String(city).trim()) confSaleFilter.city = String(city).trim();
      if (event && String(event).trim()) {
        confSaleFilter.client = { event: String(event).trim() };
      }

      const confWhere: any = {
        companyId,
        OR: [
          { serviceRating: { not: null } },
          { contactRating: { not: null } },
          { photographerRating: { not: null } },
        ],
      };
      if (Object.keys(dateFilter).length) {
        confWhere.usedAt = dateFilter;
      }
      if (Object.keys(confSaleFilter).length) {
        confWhere.sale = confSaleFilter;
      }

      const confirmations = await prisma.buyerPurchaseConfirmation.findMany({
        where: confWhere,
        select: {
          sellerId: true,
          serviceRating: true,
          contactRating: true,
          photographerRating: true,
          contactNameSnapshot: true,
          photographerIdSnapshot: true,
          photographerNameSnapshot: true,
          sale: {
            select: {
              seller: { select: { id: true, name: true } },
              client: {
                select: {
                  mainContact: true,
                  photographerId: true,
                  photographer: { select: { id: true, name: true } },
                  batch: {
                    select: {
                      photographerId: true,
                      photographer: { select: { id: true, name: true } },
                    },
                  },
                },
              },
            },
          },
        },
      });

      const addScore = (
        map: Map<string, { key: string; name: string; sum: number; count: number }>,
        key: string,
        name: string,
        rating: number | null | undefined
      ) => {
        if (typeof rating !== 'number' || rating < 1 || rating > 5) return;
        const prev = map.get(key);
        if (prev) {
          prev.sum += rating;
          prev.count += 1;
        } else {
          map.set(key, { key, name, sum: rating, count: 1 });
        }
      };

      const sellerBuckets = new Map<string, { key: string; name: string; sum: number; count: number }>();
      const contactBuckets = new Map<string, { key: string; name: string; sum: number; count: number }>();
      const photogBuckets = new Map<string, { key: string; name: string; sum: number; count: number }>();

      let totalSellerSum = 0;
      let totalSellerCount = 0;
      let totalContactSum = 0;
      let totalContactCount = 0;
      let totalPhotogSum = 0;
      let totalPhotogCount = 0;

      for (const c of confirmations) {
        if (typeof c.serviceRating === 'number' && c.serviceRating >= 1 && c.serviceRating <= 5) {
          totalSellerSum += c.serviceRating;
          totalSellerCount += 1;
          const sId = c.sale?.seller?.id || c.sellerId || 'SEM_VENDEDOR';
          const sName = c.sale?.seller?.name || 'Vendedor não identificado';
          addScore(sellerBuckets, sId, sName, c.serviceRating);
        }

        if (typeof c.contactRating === 'number' && c.contactRating >= 1 && c.contactRating <= 5) {
          totalContactSum += c.contactRating;
          totalContactCount += 1;
          const rawContact =
            c.contactNameSnapshot || c.sale?.client?.mainContact || 'Contato não identificado';
          const cleanContact = String(rawContact).trim() || 'Contato não identificado';
          addScore(contactBuckets, cleanContact.toLowerCase(), cleanContact, c.contactRating);
        }

        if (typeof c.photographerRating === 'number' && c.photographerRating >= 1 && c.photographerRating <= 5) {
          totalPhotogSum += c.photographerRating;
          totalPhotogCount += 1;
          const pId =
            c.photographerIdSnapshot ||
            c.sale?.client?.photographerId ||
            c.sale?.client?.batch?.photographerId ||
            'SEM_FOTOGRAFO';
          const pName =
            c.photographerNameSnapshot ||
            c.sale?.client?.photographer?.name ||
            c.sale?.client?.batch?.photographer?.name ||
            'Fotógrafo não identificado';
          addScore(photogBuckets, pId, pName, c.photographerRating);
        }
      }

      const toRankedList = (
        map: Map<string, { key: string; name: string; sum: number; count: number }>,
        idField: string
      ) =>
        Array.from(map.values())
          .map((item) => ({
            [idField]: item.key,
            name: item.name,
            media: Number((item.sum / item.count).toFixed(1)),
            totalAvaliacoes: item.count,
          }))
          .sort((a: any, b: any) => b.media - a.media || b.totalAvaliacoes - a.totalAvaliacoes);

      avaliacoesEquipe = {
        resumoGeral: {
          vendedor: {
            media: totalSellerCount > 0 ? Number((totalSellerSum / totalSellerCount).toFixed(1)) : null,
            totalAvaliacoes: totalSellerCount,
          },
          contato: {
            media: totalContactCount > 0 ? Number((totalContactSum / totalContactCount).toFixed(1)) : null,
            totalAvaliacoes: totalContactCount,
          },
          fotografo: {
            media: totalPhotogCount > 0 ? Number((totalPhotogSum / totalPhotogCount).toFixed(1)) : null,
            totalAvaliacoes: totalPhotogCount,
          },
        },
        porVendedor: toRankedList(sellerBuckets, 'sellerId'),
        porContato: toRankedList(contactBuckets, 'contactKey'),
        porFotografo: toRankedList(photogBuckets, 'photographerId'),
      };
    } catch (e) {
      console.error('Error in avaliacoesEquipe:', e);
    }

    // 11. Resumo Operacional Geral da Empresa
    let resumoOperacional: any = { totalClientes: 0, totalNaoVendas: 0, taxaConversaoGeral: 0 };
    try {
      const clientFilter: any = { companyId, bookStatus: { not: 'CREATED' } };
      if (city && String(city).trim()) clientFilter.city = String(city).trim();
      if (event && String(event).trim()) clientFilter.event = String(event).trim();

      const nonSaleFilter: any = { companyId, supersededAt: null };
      if (Object.keys(dateFilter).length) nonSaleFilter.date = dateFilter;
      if (city && String(city).trim()) nonSaleFilter.client = { city: String(city).trim() };

      const [totalClientes, totalNaoVendas] = await Promise.all([
        prisma.client.count({ where: clientFilter }),
        prisma.nonSale.count({ where: nonSaleFilter }),
      ]);

      const totalVendas = analiseValores?.totalVendas ?? 0;
      const baseAtendimentos = totalVendas + totalNaoVendas;
      resumoOperacional = {
        totalClientes,
        totalNaoVendas,
        taxaConversaoGeral:
          baseAtendimentos > 0
            ? Math.round((totalVendas / baseAtendimentos) * 10000) / 100
            : totalClientes > 0
            ? Math.round((totalVendas / totalClientes) * 10000) / 100
            : 0,
      };
    } catch (e) {
      console.error('Error in resumoOperacional:', e);
    }

    // Filtros disponiveis
    let allCities: any[] = [];
    let allEvents: any[] = [];
    let allBatches: any[] = [];
    try {
      allCities = await prisma.sale.findMany({
        where: buildConfirmedSaleWhere(companyId, statsOpCfg.requireSaleReceiptPhoto !== false),
        select: { city: true },
        distinct: ['city'],
      });
      const clientsWithEvents = await prisma.client.findMany({ where: { companyId }, select: { event: true } });
      allEvents = Array.from(new Set(clientsWithEvents.map(c => c.event).filter(Boolean)));
      allBatches = await prisma.bookBatch.findMany({ where: { companyId }, select: { id: true, name: true } });
    } catch (e) {
      console.error('Error in filtrosDisponiveis:', e);
    }

    let valesEmAberto: any = {
      totalVendedoresCents: 0,
      totalFotografosCents: 0,
      totalGeralCents: 0,
      qtdVendedoresComSaldo: 0,
      qtdFotografosComSaldo: 0,
    };
    try {
      valesEmAberto = await getOpenAdvancesStatsSummary(companyId);
    } catch (e) {
      console.error('Error in valesEmAberto:', e);
    }

    return res.json({
      rankingClientes, rankingCidades, analiseChildrens, rankingEventos,
      analiseValores, analiseHorarios, rankingVendedores, rankingFotografos, formasPagamento,
      avaliacoesEquipe,
      resumoOperacional,
      valesEmAberto,
      filtrosDisponiveis: {
        cidades: allCities.map(c => c.city).filter(Boolean),
        eventos: allEvents,
        lotes: allBatches,
      },
    });
  } catch (error) {
    console.error('Stats/books error:', error);
    return res.status(500).json({ error: 'Erro ao calcular estatisticas' });
  }
});

// POST /api/stats/books/ai-insights
router.post('/books/ai-insights', authenticateToken, requireCompanyFeature('estatisticasBi'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Sem empresa associada' });

    const openai = getOpenAIClient();
    if (!openai) {
      return res.status(503).json({ error: 'Chave OPENAI_API_KEY não configurada no servidor.' });
    }

    const stats = req.body;
    const prompt = `Voce e um analista de negocios especializado em empresas de fotografia.
Analise os dados abaixo e gere de 6 a 10 insights objetivos e acionaveis em portugues brasileiro.
Cada insight deve comecar com um emoji relevante. Use os numeros reais dos dados. Seja direto e util.

DADOS:
- Ticket medio geral: R$ ${stats.analiseValores?.ticketMedio ?? 'N/A'}
- Total de vendas: ${stats.analiseValores?.totalVendas ?? 'N/A'}
- Faturamento total: R$ ${stats.analiseValores?.faturamentoTotal ?? 'N/A'}
- Cidade que mais compra: ${stats.rankingCidades?.[0]?.city ?? 'N/A'} com R$ ${stats.rankingCidades?.[0]?.faturamento ?? 0}
- Evento com maior receita: ${stats.rankingEventos?.[0]?.event ?? 'N/A'} com R$ ${stats.rankingEventos?.[0]?.faturamento ?? 0}
- Melhor vendedor: ${stats.rankingVendedores?.[0]?.name ?? 'N/A'} com R$ ${stats.rankingVendedores?.[0]?.faturamento ?? 0}
- Melhor fotografo (conversao): ${stats.rankingFotografos?.[0]?.name ?? 'N/A'} com ${stats.rankingFotografos?.[0]?.conversao ?? 0}% de conversao
- Forma de pagamento dominante: ${stats.formasPagamento?.[0]?.method ?? 'N/A'} (${stats.formasPagamento?.[0]?.percentual ?? 0}%)
- Melhor dia da semana: ${stats.analiseHorarios?.melhorDia ?? 'N/A'}
- Melhor horario: ${stats.analiseHorarios?.melhorHora ?? 'N/A'}h
- Faixa etaria lucrativa: ${stats.analiseChildrens?.faixaEtariaLucrativa?.idade ?? 'N/A'} anos (${stats.analiseChildrens?.faixaEtariaLucrativa?.count ?? 0} vendas)
- Top cliente: ${stats.rankingClientes?.[0]?.name ?? 'N/A'} com ${stats.rankingClientes?.[0]?.books ?? 0} books

Retorne SOMENTE um array JSON: [{"emoji": "emoji aqui", "insight": "Texto do insight aqui."}]`;

    const completion = await openai.chat.completions.create({
      model: 'gpt-4o-mini',
      messages: [{ role: 'user', content: prompt }],
      temperature: 0.4,
      max_tokens: 1200,
    });
    const raw = completion.choices[0]?.message?.content ?? '[]';
    const cleanJson = raw.replace(/```json/g, '').replace(/```/g, '').trim();
    let insights: any[] = [];
    try { insights = JSON.parse(cleanJson); } catch { insights = [{ emoji: '🤖', insight: 'Tente novamente.' }]; }
    return res.json({ insights });
  } catch (error: any) {
    console.error('AI insights error:', error);
    if (error?.status === 429) return res.status(429).json({ error: 'Limite de requisicoes da IA atingido.' });
    return res.status(500).json({ error: 'Erro ao gerar insights com IA' });
  }
});

// GET /api/stats/rebolos
router.get('/rebolos', authenticateToken, requireCompanyFeature('rebolo'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Sem empresa associada' });

    let motivosNaoVenda: any[] = [];
    try {
      const nonSales = await prisma.nonSale.findMany({ where: { companyId }, select: { reason: true, sellerId: true, clientId: true } });
      const reasonCount: Record<string, number> = {};
      nonSales.forEach(ns => { reasonCount[ns.reason] = (reasonCount[ns.reason] ?? 0) + 1; });
      motivosNaoVenda = Object.entries(reasonCount).map(([reason, count]) => ({ reason, count })).sort((a, b) => b.count - a.count);
    } catch (e) {
      console.error('Error in motivosNaoVenda:', e);
    }

    let rebolosSold: any[] = [];
    try {
      rebolosSold = await prisma.client.findMany({
        where: { companyId, bookStatus: 'REBOLO_SOLD' },
        select: { id: true, city: true, neighborhood: true, updatedAt: true, createdAt: true, assignedSellerId: true },
      });
    } catch (e) {
      console.error('Error in rebolosSold:', e);
    }

    let cidadeRecuperacao: any[] = [];
    try {
      const reboloTotalByCity = await prisma.client.groupBy({
        by: ['city'],
        where: { companyId, bookStatus: { in: ['IN_STOCK_REBOLO', 'DISTRIBUTED_REBOLO', 'REBOLO_SOLD'] } },
        _count: { id: true },
      });
      const reboloSoldByCity: Record<string, number> = {};
      rebolosSold.forEach(c => { reboloSoldByCity[c.city ?? ''] = (reboloSoldByCity[c.city ?? ''] ?? 0) + 1; });
      cidadeRecuperacao = reboloTotalByCity.map(r => ({
        city: r.city ?? '', total: r._count.id,
        recuperados: reboloSoldByCity[r.city ?? ''] ?? 0,
        percentual: r._count.id > 0 ? Math.round(((reboloSoldByCity[r.city ?? ''] ?? 0) / r._count.id) * 10000) / 100 : 0,
      })).sort((a, b) => b.percentual - a.percentual);
    } catch (e) {
      console.error('Error in cidadeRecuperacao:', e);
    }

    let rankingVendedoresRecuperacao: any[] = [];
    try {
      const sellerRecoveryCount: Record<string, number> = {};
      rebolosSold.forEach(c => { if (c.assignedSellerId) sellerRecoveryCount[c.assignedSellerId] = (sellerRecoveryCount[c.assignedSellerId] ?? 0) + 1; });
      const recoverySellerIds = Object.keys(sellerRecoveryCount);
      const recoverySellerInfo = await prisma.user.findMany({ where: { id: { in: recoverySellerIds } }, select: { id: true, name: true } });
      const recoverySellerMap = Object.fromEntries(recoverySellerInfo.map(u => [u.id, u.name]));
      rankingVendedoresRecuperacao = Object.entries(sellerRecoveryCount)
        .map(([id, count]) => ({ sellerId: id, name: recoverySellerMap[id] ?? 'Desconhecido', recuperados: count }))
        .sort((a, b) => b.recuperados - a.recuperados);
    } catch (e) {
      console.error('Error in rankingVendedoresRecuperacao:', e);
    }

    let livrosAntigos: any[] = [];
    try {
      livrosAntigos = await prisma.client.findMany({
        where: { companyId, bookStatus: { in: ['IN_STOCK_REBOLO', 'DISTRIBUTED_REBOLO'] } },
        orderBy: { createdAt: 'asc' }, take: 10,
        select: { id: true, name: true, city: true, event: true, createdAt: true, bookStatus: true, sequenceNumber: true },
      });
    } catch (e) {
      console.error('Error in livrosAntigos:', e);
    }

    let tempoMedioRecompra = 0;
    if (rebolosSold.length > 0) {
      const totalDays = rebolosSold.reduce((acc, c) => {
        return acc + (new Date(c.updatedAt).getTime() - new Date(c.createdAt).getTime()) / (1000 * 60 * 60 * 24);
      }, 0);
      tempoMedioRecompra = Math.round(totalDays / rebolosSold.length);
    }

    const bairroRecompraCount: Record<string, number> = {};
    rebolosSold.forEach(c => { const b = c.neighborhood ?? 'Sem bairro'; bairroRecompraCount[b] = (bairroRecompraCount[b] ?? 0) + 1; });
    const bairroRecompra = Object.entries(bairroRecompraCount).map(([neighborhood, count]) => ({ neighborhood, count })).sort((a, b) => b.count - a.count).slice(0, 10);

    return res.json({ motivosNaoVenda, cidadeRecuperacao, rankingVendedoresRecuperacao, livrosAntigos, tempoMedioRecompra, bairroRecompra, totalRebolosSold: rebolosSold.length });
  } catch (error) {
    console.error('Stats/rebolos error:', error);
    return res.status(500).json({ error: 'Erro ao calcular estatisticas de rebolos' });
  }
});

export default router;
