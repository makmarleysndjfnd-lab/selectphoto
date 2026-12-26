import { Response, NextFunction } from 'express';
import { AuthRequest } from './authMiddleware';
import {
  CompanyFeatureKey,
  getCompanyFeaturesById,
  getFeatureLabelPtBr,
} from '../services/companyFeaturesService';

/**
 * Middleware de enforcement real de módulos por empresa (Etapa 59).
 * Bloqueia com HTTP 403 { code: 'FEATURE_DISABLED', feature, error } quando a funcionalidade
 * estiver desabilitada no plano da empresa do usuário autenticado.
 */
export function requireCompanyFeature(featureKey: CompanyFeatureKey) {
  return async (req: AuthRequest, res: Response, next: NextFunction): Promise<void> => {
    try {
      const role = String(req.user?.role || '').toUpperCase();
      const companyId = req.user?.companyId || null;

      // SuperAdmin operando globalmente (sem empresa vinculada em sessão de suporte) não sofre bloqueio de plano
      if (role === 'SUPER_ADMIN' && !companyId) {
        next();
        return;
      }

      if (!companyId) {
        next();
        return;
      }

      const resolved = await getCompanyFeaturesById(companyId);
      if (!resolved.features[featureKey]) {
        const label = getFeatureLabelPtBr(featureKey);
        res.status(403).json({
          code: 'FEATURE_DISABLED',
          feature: featureKey,
          error: `Funcionalidade "${label}" desabilitada no plano da empresa.`,
        });
        return;
      }

      next();
    } catch (error) {
      console.error(`[FEATURE_GUARD] Erro ao verificar módulo ${featureKey}:`, error);
      res.status(500).json({ error: 'Erro ao validar permissões do plano da empresa.' });
    }
  };
}
