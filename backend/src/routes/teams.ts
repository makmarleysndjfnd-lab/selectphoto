import { Router, Request, Response } from 'express';
import { prisma } from '../services/prisma';
import { authenticateToken, requireAdmin, AuthRequest } from '../middleware/authMiddleware';
import { requireCompanyFeature } from '../middleware/companyFeatureMiddleware';

const router = Router();
router.use(authenticateToken, requireCompanyFeature('funcionariosEquipes'));


// Get all teams
router.get('/', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const teams = await prisma.team.findMany({
      where: { companyId: req.user?.companyId }
    });
    res.json(teams);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch teams' });
  }
});

// Create team (Admin only)
router.post('/', authenticateToken, requireAdmin, async (req: AuthRequest, res: Response) => {
  const { name, type } = req.body;
  try {
    const companyId = req.user?.companyId;

    // Generate prefix automatically: find highest EQ-XXX
    const existingTeams = await prisma.team.findMany({
      where: { companyId },
      select: { prefix: true }
    });

    let maxNum = 0;
    for (const t of existingTeams) {
      if (t.prefix && t.prefix.startsWith('EQ-')) {
        const numStr = t.prefix.replace('EQ-', '');
        const num = parseInt(numStr, 10);
        if (!isNaN(num) && num > maxNum) {
          maxNum = num;
        }
      }
    }

    const nextNum = maxNum + 1;
    const generatedPrefix = `EQ-${nextNum.toString().padStart(3, '0')}`;

    const newTeam = await prisma.team.create({
      data: { name, prefix: generatedPrefix, type: type || 'PRODUCTION', companyId }
    });
    res.status(201).json(newTeam);
  } catch (error) {
    res.status(500).json({ error: 'Failed to create team.' });
  }
});
// Update team (Admin only)
router.put('/:id', authenticateToken, requireAdmin, async (req: AuthRequest, res: Response) => {
  const { id } = req.params;
  const { name, prefix, active, type } = req.body;
  try {
    const existing = await prisma.team.findUnique({ where: { id: id as string } });
    if (!existing || existing.companyId !== req.user?.companyId) {
      return res.status(404).json({ error: 'Team not found' });
    }
    const updatedTeam = await prisma.team.update({
      where: { id: id as string },
      data: { name, prefix, active, type }
    });
    res.json(updatedTeam);
  } catch (error) {
    res.status(500).json({ error: 'Failed to update team' });
  }
});

// Delete team (Admin only) - soft delete recommended or actual delete
router.delete('/:id', authenticateToken, requireAdmin, async (req: AuthRequest, res: Response) => {
  const { id } = req.params;
  try {
    const existing = await prisma.team.findUnique({ where: { id: id as string } });
    if (!existing || existing.companyId !== req.user?.companyId) {
      return res.status(404).json({ error: 'Team not found' });
    }
    await prisma.$transaction(async (tx) => {
      await tx.user.updateMany({ where: { teamId: id as string }, data: { teamId: null } });
      await tx.client.updateMany({ where: { teamId: id as string }, data: { teamId: null } });
      await tx.cost.updateMany({ where: { teamId: id as string }, data: { teamId: null } });
      await tx.team.delete({ where: { id: id as string } });
    });
    res.status(204).send();
  } catch (error) {
    res.status(500).json({ error: 'Failed to delete team. Make sure no users or clients are linked to it.' });
  }
});

export default router;
