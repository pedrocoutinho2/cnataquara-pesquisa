-- Rodada 2026.2 da Taquara e questionário v2026.2 (aprovado pela coordenação em 08/12/2026).
-- Dado de unidade: unidade = 'taquara'. contato_wa da unidade fica null até o Pedro informar [CONFIRMAR].

insert into public.pesq_questionarios (versao, publico, perguntas)
select '2026.2', p, jsonb_build_object(
  'escala', jsonb_build_array(
     jsonb_build_object('v',5,'rotulo','Excelente'), jsonb_build_object('v',4,'rotulo','Muito bom'),
     jsonb_build_object('v',3,'rotulo','Bom'), jsonb_build_object('v',2,'rotulo','Regular'),
     jsonb_build_object('v',1,'rotulo','Ruim')),
  'por_aluno', jsonb_build_array(
     jsonb_build_object('id','aulas','parte',1,'tipo','escala','texto_proprio','Como você avalia suas aulas neste semestre?','texto_outro','Como você avalia as aulas do {nome} neste semestre?'),
     jsonb_build_object('id','professor','parte',1,'tipo','escala','texto','Como você avalia o desempenho do professor?'),
     jsonb_build_object('id','fala_idioma','parte',1,'tipo','sim_nao','texto','O professor fala {idioma} durante toda a aula?'),
     jsonb_build_object('id','evolucao','parte',2,'tipo','escala','texto_proprio','Como você vê sua evolução desde que começou?','texto_outro','Como você vê a evolução do {nome} desde que começou?'),
     jsonb_build_object('id','usa_fora','parte',2,'tipo','sim_nao_texto','texto_proprio','Você usa o idioma fora da escola? (trabalho, viagem, série, conversa)','texto_outro','O {nome} usa o idioma fora da escola? (jogo, vídeo, viagem, conversa em casa)')),
  'por_pessoa', jsonb_build_array(
     jsonb_build_object('id','estrutura','parte',3,'tipo','escala','texto','Como você avalia a estrutura e a limpeza da escola? (sala, cadeiras, internet, ar condicionado)'),
     jsonb_build_object('id','recepcao','parte',3,'tipo','escala','texto','E o atendimento da recepção e da secretaria?'),
     jsonb_build_object('id','material','parte',3,'tipo','escala','texto','Como você avalia o material didático?'),
     jsonb_build_object('id','portal','parte',4,'tipo','escala','texto','Como você avalia o portal do aluno? (app CNA e CNA Net)'),
     jsonb_build_object('id','prof_online','parte',4,'tipo','escala_nunca','texto','Como você avalia o professor online para tirar dúvida?'),
     jsonb_build_object('id','comunicacao','parte',4,'tipo','escala','texto','Como você avalia a comunicação da escola com você? (aviso, recado, boletim, WhatsApp)'),
     jsonb_build_object('id','nps','parte',5,'tipo','nps','texto', case p when 'responsavel' then 'De 0 a 10, o quanto você indicaria o CNA para outro pai ou mãe?' else 'De 0 a 10, o quanto você indicaria o CNA para um amigo?' end),
     jsonb_build_object('id','comentario','parte',5,'tipo','texto_opcional','texto','Quer deixar algum comentário, elogio ou sugestão?'),
     jsonb_build_object('id','cursos_interesse','parte',6,'tipo','multipla','texto','Quais desses cursos você teria interesse em fazer no CNA?',
        'opcoes', jsonb_build_array('robotica','coreano','soft_skills','nenhum')),
     jsonb_build_object('id','cursos_para_quem','parte',6,'tipo','unica','texto','Para quem seria?','opcoes', jsonb_build_array('mim','filho','ambos')),
     jsonb_build_object('id','cursos_idade','parte',6,'tipo','numero','texto','Qual a idade do seu filho?'),
     jsonb_build_object('id','cursos_turno','parte',6,'tipo','multipla','texto','Qual turno funcionaria melhor?','opcoes', jsonb_build_array('manha','tarde','noite','sabado'))))
from unnest(array['responsavel','aluno']) p
on conflict (versao, publico) do nothing;

insert into public.pesq_rodadas (unidade, nome, inicio, fim, ativa, questionario_versao)
values ('taquara', '2026.2', date '2026-12-16', date '2027-01-31', true, '2026.2')
on conflict (unidade, nome) do nothing;
