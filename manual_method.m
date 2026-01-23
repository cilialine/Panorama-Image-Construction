% 202333180046 施维
%本方法手动定位图片中心位置
%使用高斯渐变

% 初始化画布大小（3000x2000像素）
canvasWidth = 3000; 
canvasHeight = 2000; 
canvas = zeros(canvasHeight, canvasWidth, 3, 'double'); % 空白画布
weightMap = zeros(canvasHeight, canvasWidth); % 权重矩阵，用于融合

% 图片文件夹路径
imageFolder = fullfile(pwd, 'images'); 
numImages = 20; % 图片数量

% 定义图片中心位置
centers = [
    1575, 851;
    1992, 847;
    1311, 1446;
    1524, 596;
    1471, 1145;
    1056, 598;
    583, 1150;
    962, 1446;
    608, 357;
    600, 575;
    530, 1448;
    1724, 1446;
    1520, 362;
    1941, 374;
    1117, 845;
    1967, 598;
    1079, 349;
    1034, 1154;
    608, 828;
    1909, 1147
];

% 假设每张图片大小为 600x400 像素
imageSize = [400, 600]; 

% 加载图片并融合到画布
for i = 1:numImages
    % 加载图片
    imagePath = fullfile(imageFolder, sprintf('q%d.jpg', i));
    if ~isfile(imagePath)
        error('未找到图片文件：%s', imagePath);
    end
    img = imread(imagePath);
    img = imresize(img, imageSize); % 调整大小到 600x400
    img = im2double(img); % 转为 double 类型便于计算
    
    % 获取图片中心位置
    centerX = centers(i, 1);
    centerY = centers(i, 2);
    
    % 计算图片在画布上的起始与结束位置
    halfWidth = imageSize(2) / 2;
    halfHeight = imageSize(1) / 2;
    startX = round(centerX - halfWidth);
    startY = round(centerY - halfHeight);
    endX = startX + imageSize(2) - 1;
    endY = startY + imageSize(1) - 1;
    
    % 确保坐标不越界
    startX = max(1, startX);
    startY = max(1, startY);
    endX = min(canvasWidth, endX);
    endY = min(canvasHeight, endY);
    
    % 提取当前图片有效范围
    imgStartX = 1 + max(0, 1 - (centerX - halfWidth));
    imgStartY = 1 + max(0, 1 - (centerY - halfHeight));
    imgEndX = size(img, 2) - max(0, (centerX + halfWidth) - canvasWidth);
    imgEndY = size(img, 1) - max(0, (centerY + halfHeight) - canvasHeight);
    img = img(imgStartY:imgEndY, imgStartX:imgEndX, :);
    
    % 创建当前图片的权重矩阵（使用高斯渐变）
    [h, w, ~] = size(img);
    [X, Y] = meshgrid(linspace(-1, 1, w), linspace(-1, 1, h));
    weight = exp(-4 * (X.^2 + Y.^2)); % 高斯权重，消除黑边
    weight = repmat(weight, 1, 1, 3); % 三通道
    
    % 融合图片到画布
    canvas(startY:endY, startX:endX, :) = canvas(startY:endY, startX:endX, :) + img .* weight;
    weightMap(startY:endY, startX:endX) = weightMap(startY:endY, startX:endX) + weight(:, :, 1);
end

% 归一化画布（避免亮度偏差）
canvas = canvas ./ max(weightMap, 1e-3);

% 显示结果
imshow(canvas);
title('优化后的完整拼接图像');

% 保存结果
imwrite(canvas, 'manual_photo.jpg');

