% 202333180046 施维

% 代码特征：
% 1. 自动加载指定文件夹中的多张图像（支持 JPG/PNG）。
% 2. 改进的相位相关（Improved Phase Correlation）用于快速、可靠地判断图像重叠关系。
% 3. 自动图像排序（Auto-Sorting）基于峰值矩阵确定最佳拼接顺序。
% 4. 智能拼接（Intelligent Stitching）：
%    - SURF 特征匹配 + RANSAC 动态调整参数
%    - 渐进式尝试多种变换类型（similarity → affine → projective）
%    - 支持曝光补偿和 Alpha 融合，减少拼接痕迹
%    - 带失败重试机制，最大化拼接成功率
% 5. 智能裁剪（Smart Crop）根据有效区域裁剪全景图，去除黑边。
% 6. 后处理（Post-Processing）：对比度增强 + 轻微降噪。
% 7. 可视化与统计：
%    - 显示相位相关峰值矩阵
%    - 显示拼接过程统计图表（特征点/内点/峰值/重试次数）

% 输出产物：
% 1. panorama_uncropped.png  → 未裁剪的完整全景图
% 2. panorama_cropped.png    → 智能裁剪后的全景图
% 3. stitching_log.txt       → 拼接过程日志
% 4. 可选图形窗口：
%    - 最终裁剪与未裁剪全景对比
%    - 相位相关峰值矩阵
%    - 拼接过程统计分析图表

% 目前处理结果很不稳定，有时能很好处理，有时拼接图像则较奇怪。最好的处理结果已放置在Auto_uncropped_photo.png和Auto_cropped_photo.png中。

function panorama_enhanced()

%% ==================== 参数配置 ====================
imFolder = 'C:\Users\11364\Downloads\ipcv assignment2\ipcv assignment2\images';

% 图像处理参数
params.maxDim = 800;                    % 图像最大尺寸（推荐600-1000）
params.phaseResizeMethod = 'bilinear';  % 相位相关resize方法

% 特征匹配参数
params.baseMinInliers = 6;              % 基准最小内点数
params.baseMatchRatio = 0.8;            % 基准匹配比率
params.baseMaxDistance = 4;             % 基准RANSAC距离（提高容错）

% 动态调整参数
params.enableDynamicParams = true;      % 启用动态参数
params.retryOnFailure = true;           % 失败时重试
params.maxRetries = 20;                  % 最大重试次数

% 变换与融合
params.transformTypes = {'similarity', 'affine'};  % 多种变换类型（按顺序尝试）
params.blendWidth = 50;                 % 融合区域宽度
params.enableExposureComp = true;       % 曝光补偿
params.exposureGainLimit = 1.3;         % 曝光增益限制

% 裁剪参数
params.enableCropping = true;           % 是否裁剪
params.cropThreshold = 0.5;             % 裁剪阈值
params.saveBothVersions = true;         % 保存裁剪+未裁剪两个版本

% 显示选项
params.showSteps = true;                % 显示中间步骤
params.showPeakMatrix = true;           % 显示峰值矩阵
params.showProgress = true;             % 显示拼接进度

% 输出文件
params.outputCropped = 'panorama_cropped.png';
params.outputUncropped = 'panorama_uncropped.png';
params.logFile = 'stitching_log.txt';

perfStats = struct();
perfStats.startTime = tic;

% 打开日志
logFID = fopen(params.logFile, 'w');
fprintf(logFID, '=== Enhanced Panorama Stitching Log ===\n');
fprintf(logFID, 'Time: %s\n\n', datestr(now));

%% ==================== STEP 1: 图像加载 ====================
fprintf('【步骤 1/6】图像加载 Loading Images...\n');
tLoad = tic;

imgFiles = dir(fullfile(imFolder, '*.jpg'));
if isempty(imgFiles), imgFiles = dir(fullfile(imFolder, '*.png')); end
N = numel(imgFiles);

fprintf('发现 %d 张图像\n', N);
fprintf(logFID, '图像数量: %d\n', N);

imgs = cell(1,N);
imgNames = cell(1,N);

for i=1:N
    I = imread(fullfile(imFolder, imgFiles(i).name));
    imgNames{i} = imgFiles(i).name;
    
    if size(I,3)==1
        I = repmat(I,1,1,3);
    end
    I = im2double(I);
    
    scale = min(1, params.maxDim / max(size(I,1), size(I,2)));
    if scale < 1
        I = imresize(I, scale);
    end
    imgs{i} = I;
end

perfStats.loadTime = toc(tLoad);
fprintf('✓ 加载完成 [%.2fs]\n\n', perfStats.loadTime);

%% ==================== STEP 2: 改进的相位相关 ====================
fprintf('【步骤 2/6】相位相关计算 Phase Correlation (论文核心方法)\n');
tPhase = tic;

peakMat = zeros(N,N);
fprintf('进度: ');

for i=1:N
    if mod(i,5)==0 || i==N
        fprintf('%d/%d ', i, N);
    end
    
    for j=i+1:N
        % 使用改进的相位相关函数
        peakMat(i,j) = improvedPhaseCorrelation(imgs{i}, imgs{j});
        peakMat(j,i) = peakMat(i,j);
    end
end
fprintf('\n');

% 归一化
peakMat = peakMat / max(peakMat(:));

perfStats.phaseTime = toc(tPhase);
fprintf('✓ 相位相关完成 [%.2fs]\n', perfStats.phaseTime);
fprintf('  最大峰值: %.4f\n', max(peakMat(:)));
fprintf('  平均峰值: %.4f\n', mean(peakMat(peakMat>0)));

% 可视化峰值矩阵
if params.showPeakMatrix
    visualizePeakMatrix(peakMat, imgNames);
end
fprintf('\n');

%% ==================== STEP 3: 自动排序 ====================
fprintf('【步骤 3/6】自动图像排序 Auto-Sorting (论文算法)\n');
tSort = tic;

% 找最大峰值对
[maxPeak, linIdx] = max(peakMat(:));
[startImg1, startImg2] = ind2sub(size(peakMat), linIdx);

fprintf('起始图像对: #%d (%s) & #%d (%s)\n', ...
    startImg1, imgNames{startImg1}, startImg2, imgNames{startImg2});
fprintf('相关峰值: %.4f (越大越好)\n', maxPeak);

% 初始化排序
order = [startImg1, startImg2];
remaining = setdiff(1:N, order);

% 记录每张图的添加信息
additionInfo = struct();
additionInfo.order = order;
additionInfo.scores = [maxPeak];

% 迭代添加
while ~isempty(remaining)
    scores = zeros(1, numel(remaining));
    for rIdx = 1:numel(remaining)
        imgIdx = remaining(rIdx);
        scores(rIdx) = sum(peakMat(order, imgIdx));
    end
    
    [bestScore, bestIdx] = max(scores);
    bestImg = remaining(bestIdx);
    
    order = [order, bestImg];
    additionInfo.scores(end+1) = bestScore;
    remaining(bestIdx) = [];
end

perfStats.sortTime = toc(tSort);
fprintf('排序完成 [%.2fs]\n', perfStats.sortTime);
fprintf('最终顺序: [%s]\n', num2str(order));
fprintf(logFID, '排序结果: %s\n', mat2str(order));
fprintf('\n');

%% ==================== STEP 4: 智能拼接 ====================
fprintf('【步骤 4/6】智能拼接 Intelligent Stitching\n');
tStitch = tic;

panorama = imgs{order(1)};
panoramaMask = true(size(panorama,1), size(panorama,2));

fprintf('基础图像: #%d (%s)\n\n', order(1), imgNames{order(1)});

successCount = 1;
failedImages = [];
stitchDetails = cell(N-1, 1);

for idx = 2:N
    imgIdx = order(idx);
    fprintf('【%d/%d】拼接 #%d (%s)\n', idx, N, imgIdx, imgNames{imgIdx});
    
    currentImg = imgs{imgIdx};
    
    % 获取相位相关峰值（用于动态调整参数）
    phasePeak = max(peakMat(order(1:idx-1), imgIdx));
    fprintf('  与当前mosaic的最大相关峰值: %.4f\n', phasePeak);
    
    % 尝试拼接（带重试机制）
    [success, tform, numInliers, numFeatures, retryCount] = ...
        tryStitchWithRetry(panorama, currentImg, phasePeak, params);
    
    if success
        % 检测使用的变换类型
        if isa(tform, 'affine2d')
            transformUsed = 'affine';
        else
            transformUsed = 'similarity';
        end
        
        % 记录详情
        stitchDetails{idx-1} = struct('imgIdx', imgIdx, 'success', true, ...
            'numFeatures', numFeatures, 'numInliers', numInliers, ...
            'phasePeak', phasePeak, 'retries', retryCount, 'transform', transformUsed);
        
        fprintf('  ✓ 成功! 特征点:%d, 内点:%d [%s]', numFeatures, numInliers, transformUsed);
        if retryCount > 0
            fprintf(' (尝试%d次)', retryCount+1);
        end
        fprintf('\n');
        
        % 执行拼接
        [panorama, panoramaMask] = performStitching(...
            panorama, panoramaMask, currentImg, tform, params);
        
        successCount = successCount + 1;
        fprintf('  当前全景: %d x %d 像素\n', size(panorama,2), size(panorama,1));
        
    else
        stitchDetails{idx-1} = struct('imgIdx', imgIdx, 'success', false, ...
            'phasePeak', phasePeak);
        fprintf('  ✗ 失败 (相关峰值:%.4f, 可能无重叠)\n', phasePeak);
        failedImages(end+1) = imgIdx;
    end
    fprintf('\n');
end

% 对失败图像进行二次尝试（使用极度宽松参数）
if ~isempty(failedImages)
    fprintf('\n');
    fprintf('对失败图像进行二次尝试（极度宽松参数）\n');
    
    % 创建极度宽松的参数
    retryParams = params;
    retryParams.baseMinInliers = 3;
    retryParams.baseMatchRatio = 0.92;
    retryParams.baseMaxDistance = 10;
    retryParams.transformTypes = {'affine', 'projective'};  % 尝试更灵活的变换
    
    recoveredImages = [];
    for i = 1:length(failedImages)
        imgIdx = failedImages(i);
        
        % 计算与所有已拼接图像的相关峰值
        alreadyStitched = setdiff(order, failedImages);
        phasePeak = max(peakMat(alreadyStitched, imgIdx));
        
        fprintf('【二次尝试】#%d (%s), 峰值: %.4f\n', imgIdx, imgNames{imgIdx}, phasePeak);
        
        currentImg = imgs{imgIdx};
        [success, tform, numInliers, numFeatures, retryCount] = ...
            tryStitchWithRetry(panorama, currentImg, phasePeak, retryParams);
        
        if success
            % 检测变换类型
            if isa(tform, 'projective2d')
                transformUsed = 'projective';
            elseif isa(tform, 'affine2d')
                transformUsed = 'affine';
            else
                transformUsed = 'similarity';
            end
            
            fprintf('二次尝试成功! 特征点:%d, 内点:%d [%s]\n', ...
                numFeatures, numInliers, transformUsed);
            
            % 执行拼接
            [panorama, panoramaMask] = performStitching(...
                panorama, panoramaMask, currentImg, tform, params);
            
            successCount = successCount + 1;
            recoveredImages(end+1) = imgIdx;
            fprintf('  当前全景: %d x %d 像素\n\n', size(panorama,2), size(panorama,1));
        else
            fprintf(' 二次尝试仍然失败\n\n');
        end
    end
    
    % 更新失败列表
    if ~isempty(recoveredImages)
        failedImages = setdiff(failedImages, recoveredImages);
        fprintf('二次尝试恢复了 %d 张图像!\n\n', length(recoveredImages));
    else
        fprintf('二次尝试未能恢复任何图像\n\n');
    end
end

perfStats.stitchTime = toc(tStitch);
fprintf('拼接完成! 成功率: %d/%d (%.1f%%)\n', ...
    successCount, N, 100*successCount/N);
fprintf('  耗时: [%.2fs]\n', perfStats.stitchTime);

if ~isempty(failedImages)
    fprintf('  最终失败图像: %s\n', mat2str(failedImages));
    fprintf('  提示: 这些图像可能确实与其他图像无重叠区域\n');
end
fprintf('\n');

%% ==================== STEP 5: 保存未裁剪版本 ====================
fprintf('【步骤 5/6】保存未裁剪版本\n');

% 后处理
panoramaProcessed = postProcess(panorama);
imwrite(im2uint8(panoramaProcessed), params.outputUncropped);

fprintf('已保存未裁剪版本: %s\n', params.outputUncropped);
fprintf('  尺寸: %d x %d\n\n', size(panoramaProcessed,2), size(panoramaProcessed,1));

%% ==================== STEP 6: 智能裁剪并保存 ====================
if params.enableCropping
    fprintf('【步骤 6/6】智能裁剪\n');
    tCrop = tic;
    
    panoramaCropped = smartCrop(panoramaProcessed, params.cropThreshold);
    
    if ~isempty(panoramaCropped)
        imwrite(im2uint8(panoramaCropped), params.outputCropped);
        
        fprintf(' 智能裁剪完成\n');
        fprintf(' 原始: %d x %d\n', size(panoramaProcessed,2), size(panoramaProcessed,1));
        fprintf(' 裁剪: %d x %d\n', size(panoramaCropped,2), size(panoramaCropped,1));
        fprintf(' 已保存: %s\n', params.outputCropped);
    else
        fprintf('裁剪失败，使用未裁剪版本\n');
        panoramaCropped = panoramaProcessed;
    end
    
    perfStats.cropTime = toc(tCrop);
else
    panoramaCropped = panoramaProcessed;
    perfStats.cropTime = 0;
end

perfStats.totalTime = toc(perfStats.startTime);
fprintf('\n');


% 显示两个版本
figure('Name', '最终结果对比', 'Position', [50, 50, 1400, 700]);

subplot(1,2,1);
imshow(panoramaProcessed);
title(sprintf('未裁剪版本 (%dx%d)', size(panoramaProcessed,2), size(panoramaProcessed,1)), ...
    'FontSize', 12, 'FontWeight', 'bold');

subplot(1,2,2);
imshow(panoramaCropped);
title(sprintf('裁剪版本 (%dx%d)', size(panoramaCropped,2), size(panoramaCropped,1)), ...
    'FontSize', 12, 'FontWeight', 'bold');

sgtitle(sprintf('全景拼接完成 - 总耗时: %.1fs', perfStats.totalTime), ...
    'FontSize', 14, 'FontWeight', 'bold');

%% ==================== 性能报告 ====================

fprintf('性能统计 PERFORMANCE REPORT\n');

fprintf('图像总数:         %d\n', N);
fprintf('成功拼接:         %d (%.1f%%)\n', successCount, 100*successCount/N);
fprintf('失败图像:         %d\n', length(failedImages));

fprintf('加载时间:         %.2fs\n', perfStats.loadTime);
fprintf('相位相关:         %.2fs\n', perfStats.phaseTime);
fprintf('自动排序:         %.2fs\n', perfStats.sortTime);
fprintf('智能拼接:         %.2fs\n', perfStats.stitchTime);
fprintf('智能裁剪:         %.2fs\n', perfStats.cropTime);

fprintf('总耗时:           %.2fs\n', perfStats.totalTime);


% 保存统计图表
if params.showSteps
    plotStatistics(stitchDetails, order, imgNames, peakMat);
end

% 写入日志
fprintf(logFID, '\n性能统计:\n');
fprintf(logFID, '总时间: %.2fs\n', perfStats.totalTime);
fprintf(logFID, '成功率: %d/%d (%.1f%%)\n', successCount, N, 100*successCount/N);
fclose(logFID);

fprintf('日志已保存: %s\n\n', params.logFile);
fprintf('拼接完成!\n');
fprintf('裁剪版本: %s\n', params.outputCropped);
fprintf('完整版本: %s\n\n', params.outputUncropped);

end % 主函数结束


%% ==================== 辅助函数 ====================

function peak = improvedPhaseCorrelation(img1, img2)
% 改进的相位相关算法（论文核心）
% 改进点：
% 1. 统一图像尺寸
% 2. 使用窗函数减少边缘效应
% 3. 归一化处理

g1 = rgb2gray(im2single(img1));
g2 = rgb2gray(im2single(img2));

% 统一尺寸（使用较小的）
minH = min(size(g1,1), size(g2,1));
minW = min(size(g1,2), size(g2,2));
g1 = imresize(g1, [minH, minW], 'bilinear');
g2 = imresize(g2, [minH, minW], 'bilinear');

% Hanning窗函数（减少边缘效应）
window = hann(minH) * hann(minW)';
g1 = g1 .* window;
g2 = g2 .* window;

% FFT
F1 = fft2(g1);
F2 = fft2(g2);

% 相位相关（论文公式3-4）
R = F1 .* conj(F2);
R = R ./ (abs(R) + eps);

% 逆FFT
r = abs(ifft2(R));

% 峰值
peak = max(r(:));
end


function [success, tform, numInliers, numFeatures, retryCount] = ...
    tryStitchWithRetry(panorama, currentImg, phasePeak, params)
% 智能拼接尝试（渐进式策略）
% 
% 核心改进:
% 1. 根据相位相关峰值动态调整参数（极度宽松）
% 2. 渐进式尝试多种变换类型（similarity → affine）
% 3. 每种变换类型都有多次重试机会

success = false;
tform = [];
numInliers = 0;
numFeatures = 0;
retryCount = 0;

% 根据相位相关峰值设置极度宽松的参数
if phasePeak > 0.4  % 高置信度 - 非常宽松
    minInliers = 3;
    matchRatio = 0.9;
    maxDistance = 8;
    confidence = 90;
    maxTrials = 30000;
elseif phasePeak > 0.25  % 中高置信度 - 很宽松
    minInliers = 4;
    matchRatio = 0.88;
    maxDistance = 7;
    confidence = 92;
    maxTrials = 25000;
elseif phasePeak > 0.15  % 中等置信度 - 宽松
    minInliers = 5;
    matchRatio = 0.85;
    maxDistance = 6;
    confidence = 94;
    maxTrials = 20000;
else  % 低置信度 - 标准
    minInliers = 6;
    matchRatio = 0.82;
    maxDistance = 5;
    confidence = 96;
    maxTrials = 15000;
end

% 特征检测（使用较低阈值获得更多特征）
grayPano = rgb2gray(im2single(panorama));
grayCurr = rgb2gray(im2single(currentImg));

metricThreshold = 180;  % 降低特征检测阈值
ptsPano = detectSURFFeatures(grayPano, 'MetricThreshold', metricThreshold);
ptsCurr = detectSURFFeatures(grayCurr, 'MetricThreshold', metricThreshold);

[featPano, validPtsPano] = extractFeatures(grayPano, ptsPano);
[featCurr, validPtsCurr] = extractFeatures(grayCurr, ptsCurr);

% 尝试不同的变换类型（渐进式）
for transformIdx = 1:length(params.transformTypes)
    transformType = params.transformTypes{transformIdx};
    
    % 每种变换类型尝试多次，逐步放宽参数
    maxAttemptsPerTransform = 4;
    
    for attempt = 1:maxAttemptsPerTransform
        try
            % 特征匹配（每次尝试调整参数）
            currentMatchRatio = min(0.95, matchRatio + (attempt-1)*0.03);
            
            indexPairs = matchFeatures(featPano, featCurr, 'Unique', true, ...
                'MaxRatio', currentMatchRatio, 'MatchThreshold', 15);
            
            numFeatures = size(indexPairs, 1);
            
            if numFeatures < 4
                % 特征点不足，尝试下一次
                continue;
            end
            
            matchedPano = validPtsPano(indexPairs(:,1));
            matchedCurr = validPtsCurr(indexPairs(:,2));
            
            % 动态调整RANSAC参数
            currentMaxDistance = maxDistance + (attempt-1)*1.5;
            currentConfidence = max(85, confidence - (attempt-1)*3);
            currentMaxTrials = maxTrials + (attempt-1)*5000;
            currentMinInliers = max(3, minInliers - (attempt-1)*1);
            
            % RANSAC估计变换
            [tform, inlierIdx] = estimateGeometricTransform2D(...
                matchedCurr, matchedPano, transformType, ...
                'MaxNumTrials', currentMaxTrials, ...
                'Confidence', currentConfidence, ...
                'MaxDistance', currentMaxDistance);
            
            numInliers = sum(inlierIdx);
            
            % 检查内点数
            if numInliers >= currentMinInliers
                % 成功！
                success = true;
                retryCount = (transformIdx-1)*maxAttemptsPerTransform + (attempt-1);
                return;
            end
            
        catch ME
            % 捕获错误，继续下一次尝试
            continue;
        end
    end
end

% 所有尝试都失败
success = false;
end


function [newPanorama, newMask] = performStitching(...
    panorama, panoramaMask, currentImg, tform, params)
% 执行实际的拼接操作

% 计算输出范围
[xlimPano, ylimPano] = outputLimits(projective2d(eye(3)), ...
    [1 size(panorama,2)], [1 size(panorama,1)]);
[xlimCurr, ylimCurr] = outputLimits(tform, ...
    [1 size(currentImg,2)], [1 size(currentImg,1)]);

xMin = floor(min(xlimPano(1), xlimCurr(1)));
xMax = ceil(max(xlimPano(2), xlimCurr(2)));
yMin = floor(min(ylimPano(1), ylimCurr(1)));
yMax = ceil(max(ylimPano(2), ylimCurr(2)));

width = xMax - xMin + 1;
height = yMax - yMin + 1;

outputView = imref2d([height, width], [xMin xMax], [yMin yMax]);

% 变换图像
warpedCurr = imwarp(currentImg, tform, 'OutputView', outputView, 'SmoothEdges', true);
warpedPano = imwarp(panorama, projective2d(eye(3)), 'OutputView', outputView);

maskCurr = imwarp(true(size(currentImg,1), size(currentImg,2)), tform, 'OutputView', outputView);
maskPano = imwarp(panoramaMask, projective2d(eye(3)), 'OutputView', outputView);

% 曝光补偿
if params.enableExposureComp
    overlapMask = maskPano & maskCurr;
    if sum(overlapMask(:)) > 500
        for c=1:3
            overlapPano = warpedPano(:,:,c);
            overlapCurr = warpedCurr(:,:,c);
            
            meanPano = mean(overlapPano(overlapMask));
            meanCurr = mean(overlapCurr(overlapMask));
            
            if meanCurr > 0.01
                gain = meanPano / meanCurr;
                gain = max(1/params.exposureGainLimit, min(params.exposureGainLimit, gain));
                warpedCurr(:,:,c) = warpedCurr(:,:,c) * gain;
            end
        end
    end
end

% Alpha融合
newPanorama = alphaBlend(warpedPano, warpedCurr, maskPano, maskCurr, params.blendWidth);
newMask = maskPano | maskCurr;
end


function result = alphaBlend(img1, img2, mask1, mask2, blendWidth)
% Alpha融合（避免黑色光晕）

overlapMask = mask1 & mask2;

if any(overlapMask(:))
    dist1 = bwdist(~mask1);
    dist2 = bwdist(~mask2);
    
    alpha = zeros(size(mask1));
    alpha(overlapMask) = dist1(overlapMask) ./ (dist1(overlapMask) + dist2(overlapMask) + eps);
    
    alpha = min(alpha, blendWidth);
    alpha = alpha / blendWidth;
    alpha = imgaussfilt(alpha, blendWidth/5);
    
    alpha3 = repmat(alpha, [1 1 3]);
    
    result = zeros(size(img1));
    result(repmat(mask1,[1 1 3])) = img1(repmat(mask1,[1 1 3]));
    result(repmat(mask2,[1 1 3])) = img2(repmat(mask2,[1 1 3]));
    result(repmat(overlapMask,[1 1 3])) = ...
        img1(repmat(overlapMask,[1 1 3])) .* (1-alpha3(repmat(overlapMask,[1 1 3]))) + ...
        img2(repmat(overlapMask,[1 1 3])) .* alpha3(repmat(overlapMask,[1 1 3]));
else
    result = zeros(size(img1));
    result(repmat(mask1,[1 1 3])) = img1(repmat(mask1,[1 1 3]));
    result(repmat(mask2,[1 1 3])) = img2(repmat(mask2,[1 1 3]));
end
end


function croppedImg = smartCrop(img, threshold)
% 智能裁剪（改进版）

grayImg = rgb2gray(img);
validMask = grayImg > 0.01;  % 更宽松的阈值

% 形态学处理（填充小孔洞）
validMask = imclose(validMask, strel('disk', 10));
validMask = imfill(validMask, 'holes');

% 水平和垂直投影
horizProj = sum(validMask, 1);
vertProj = sum(validMask, 2);

% 使用更宽松的阈值
validCols = find(horizProj > threshold * max(horizProj));
validRows = find(vertProj > threshold * max(vertProj));

if ~isempty(validRows) && ~isempty(validCols)
    croppedImg = img(validRows(1):validRows(end), validCols(1):validCols(end), :);
else
    croppedImg = img;
end
end


function processedImg = postProcess(img)
% 后处理（对比度增强+降噪）

img = im2single(img);
img = imadjust(img, stretchlim(img, [0.01 0.99]));
img = imgaussfilt(img, 0.5);
processedImg = img;
end


function visualizePeakMatrix(peakMat, imgNames)
% 可视化相位相关峰值矩阵

figure('Name', '相位相关峰值矩阵', 'Position', [100, 100, 800, 700]);
imagesc(peakMat);
colorbar;
colormap(jet);
title('归一化相关峰值矩阵 (值越大=重叠越好)', 'FontSize', 14, 'FontWeight', 'bold');
xlabel('图像索引', 'FontSize', 12);
ylabel('图像索引', 'FontSize', 12);

% 标注高峰值
[rows, cols] = size(peakMat);
for i=1:min(10, rows)
    for j=1:min(10, cols)
        if i~=j && peakMat(i,j) > 0.4
            text(j, i, sprintf('%.2f', peakMat(i,j)), ...
                'HorizontalAlignment', 'center', 'Color', 'white', ...
                'FontWeight', 'bold', 'FontSize', 8);
        end
    end
end
end


function plotStatistics(stitchDetails, order, imgNames, peakMat)
% 绘制统计图表 - 完全使用MATLAB标准语法

figure('Name', '拼接统计', 'Position', [100, 100, 1200, 600]);

% 子图1：成功/失败统计
subplot(2,2,1);
successFlags = zeros(1, numel(stitchDetails));
for i = 1:numel(stitchDetails)
    if stitchDetails{i}.success
        successFlags(i) = 1;
    end
end
bar(successFlags);
title('拼接成功率', 'FontSize', 12, 'FontWeight', 'bold');
xlabel('图像索引');
ylabel('成功(1)/失败(0)');
ylim([0 1.2]);
grid on;

% 子图2：特征点和内点数
subplot(2,2,2);
numFeats = zeros(1, numel(stitchDetails));
numInliers = zeros(1, numel(stitchDetails));
for i = 1:numel(stitchDetails)
    if stitchDetails{i}.success && isfield(stitchDetails{i}, 'numFeatures')
        numFeats(i) = stitchDetails{i}.numFeatures;
        numInliers(i) = stitchDetails{i}.numInliers;
    end
end
bar([numFeats; numInliers]');
title('特征点与内点数', 'FontSize', 12, 'FontWeight', 'bold');
xlabel('图像索引');
ylabel('数量');
legend('特征点', '内点');
grid on;

% 子图3：相关峰值
subplot(2,2,3);
peaks = zeros(1, numel(stitchDetails));
for i = 1:numel(stitchDetails)
    peaks(i) = stitchDetails{i}.phasePeak;
end
bar(peaks);
title('相位相关峰值', 'FontSize', 12, 'FontWeight', 'bold');
xlabel('图像索引');
ylabel('峰值');
grid on;

% 子图4：重试次数
subplot(2,2,4);
retries = zeros(1, numel(stitchDetails));
for i = 1:numel(stitchDetails)
    if stitchDetails{i}.success && isfield(stitchDetails{i}, 'retries')
        retries(i) = stitchDetails{i}.retries;
    end
end
bar(retries);
title('重试次数', 'FontSize', 12, 'FontWeight', 'bold');
xlabel('图像索引');
ylabel('重试次数');
grid on;

sgtitle('拼接过程统计分析', 'FontSize', 14, 'FontWeight', 'bold');
end